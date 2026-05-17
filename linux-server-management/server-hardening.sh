#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────────────────
#  SERVER HARDENING & SECURITY AUDIT SCRIPT
#  Military-grade security assessment for Linux servers
# ─────────────────────────────────────────────────────────

if [ -z "${TERM:-}" ] || ! command -v tput &>/dev/null || ! tput sgr0 &>/dev/null 2>&1; then
    BOLD="" RED="" GREEN="" YELLOW="" BLUE="" RESET=""
else
    BOLD="$(tput bold 2>/dev/null)"  RED="$(tput setaf 1 2>/dev/null)"
    GREEN="$(tput setaf 2 2>/dev/null)" YELLOW="$(tput setaf 3 2>/dev/null)"
    BLUE="$(tput setaf 4 2>/dev/null)" RESET="$(tput sgr0 2>/dev/null)"
fi

TARGET=""
OUTPUT_DIR=""
OUTPUT_FILE=""
MODE="full"
TIMESTAMP=""
QUIET=false
PARALLEL=false
SSL_TIMEOUT=0
PARALLEL_TMP_DIR=""

declare -A SECTION_FILES
SECTION_ORDER=(system_info port_scan service_detection nikto ssl dns firewall ssh users perms services kernel updates headers)
BG_PIDS=()

show_help() {
    cat <<'HELP'
Usage: sudo ./server-hardening.sh <target> [options]
   or: sudo ./server-hardening.sh -t <target> [options]

Required:
  <target>                     IP address, domain, or URL to audit
  -t, --target <IP|domain|URL>   Same as positional argument

Options:
  -o, --output <dir>             Output directory (default: ./audit-<target>-<timestamp>)
  -m, --mode <mode>              Scan mode: quick, full, stealth (default: full)
  -q, --quiet                    Suppress verbose output
    -p, --parallel                 Run independent checks in parallel (faster)
    --ssl-timeout <seconds>        Max seconds for SSL audit (0 = no limit)
  -h, --help                     Show this help message

Modes:
  quick    - Fast port scan, basic service detection, common vuln checks
  full     - Comprehensive: all quick + full vuln scan, SSL audit, DNS recon
  stealth  - SYN stealth scan, minimal noise, evasion techniques

Examples:
  sudo ./server-hardening.sh 192.168.1.1
  sudo ./server-hardening.sh example.com -m stealth -o /tmp/report
HELP
    exit 0
}

log()  { local c="$1"; shift; printf '%s' "${c}"; printf '[%s]' "$(date '+%H:%M:%S')"; printf '%s' "${RESET}"; printf ' %s\n' "$*"; }
info() { log "$BLUE" "INFO" "$*"; }
ok()   { log "$GREEN" "OK" "$*"; }
warn() { log "$YELLOW" "WARN" "$*"; }
fail() { log "$RED" "FAIL" "$*"; }

write_section() {
    local heading="$1"
    printf "\n%s\n%s\n%s\n\n" \
        "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" \
        "  ${heading}" \
        "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" \
        >> "$OUTPUT_FILE"
}

append_result() {
    local status="$1" detail="$2"
    printf "  [%s] %s\n" "$status" "$detail" >> "$OUTPUT_FILE"
}

die() { fail "$*"; exit 1; }

cleanup() {
    local rc=$?
    if [ "$rc" -ne 0 ] && [ "$QUIET" = false ]; then
        if [ -n "$OUTPUT_DIR" ] && [ -d "$OUTPUT_DIR" ]; then
            warn "Script exited with code $rc — partial results may exist in $OUTPUT_DIR"
        fi
    fi
    rm -f /tmp/ssg_scan_tcp.txt /tmp/ssg_scan_udp.txt /tmp/ssg_progress_*
    [ -n "${PARALLEL_TMP_DIR:-}" ] && rm -rf "$PARALLEL_TMP_DIR"
    exit "$rc"
}
trap cleanup EXIT INT TERM

# ── Progress display ──────────────────────────────────────────

run_progress() {
    local label="$1"
    shift
    local stderr_tmp
    stderr_tmp=$(mktemp /tmp/ssg_progress_stderr.XXXXXX) || return 1

    if [ "${NO_PROGRESS:-false}" = "true" ] || [ "$QUIET" = true ]; then
        set +e
        "$@" >/dev/null 2>"$stderr_tmp"
        local rc=$?
        set -e
        rm -f "$stderr_tmp"
        return "$rc"
    fi

    "$@" >/dev/null 2>"$stderr_tmp" &
    local pid=$!

    local spin='-\|/'
    local i=0 start=$SECONDS
    local pct=""

    while true; do
        if ! kill -0 "$pid" 2>/dev/null; then
            break
        fi
        local elapsed=$((SECONDS - start))
        local h=$((elapsed/3600)) m=$(((elapsed%3600)/60)) s=$((elapsed%60))

        local new_pct
        new_pct=$(grep -oP 'About \K[\d.]+(?=% done)' "$stderr_tmp" 2>/dev/null || true)
        local latest
        latest=$(echo "$new_pct" | tail -1)
        [ -n "$latest" ] && pct="$latest"

        printf '\r[%5s%%] [%02d:%02d:%02d] %s %c' "${pct:----}" "$h" "$m" "$s" "$label" "${spin:$i:1}"
        i=$(( (i+1) % 4 ))
        sleep 0.5
    done

    set +e
    wait "$pid"
    local rc=$?
    set -e
    local elapsed=$((SECONDS - start))
    local h=$((elapsed/3600)) m=$(((elapsed%3600)/60)) s=$((elapsed%60))

    rm -f "$stderr_tmp"

    if [ "$rc" -eq 0 ]; then
        printf '\r[  OK  ] [%02d:%02d:%02d] %s\n' "$h" "$m" "$s" "$label"
    else
        printf '\r[ FAIL ] [%02d:%02d:%02d] %s\n' "$h" "$m" "$s" "$label"
    fi

    return "$rc"
}

# ── Parallel execution helpers ───────────────────────────────

init_parallel() {
    PARALLEL_TMP_DIR=$(mktemp -d /tmp/ssg_parallel.XXXXXX) || die "Could not create temp dir"
}

run_section() {
    local key="$1"; shift
    local tmp="${PARALLEL_TMP_DIR}/${key}.txt"
    SECTION_FILES["$key"]="$tmp"
    ( OUTPUT_FILE="$tmp"; "$@" ) || true
}

run_section_bg() {
    local key="$1"; shift
    local tmp="${PARALLEL_TMP_DIR}/${key}.txt"
    SECTION_FILES["$key"]="$tmp"
    ( NO_PROGRESS=true OUTPUT_FILE="$tmp"; "$@" ) &
    BG_PIDS+=("$!")
}

wait_sections() {
    local pid
    for pid in "${BG_PIDS[@]}"; do
        wait "$pid" || true
    done
    BG_PIDS=()
}

append_sections() {
    local key file
    for key in "${SECTION_ORDER[@]}"; do
        file="${SECTION_FILES[$key]-}"
        if [ -n "$file" ] && [ -f "$file" ]; then
            cat "$file" >> "$OUTPUT_FILE"
        fi
    done
}

run_parallel_sections() {
    init_parallel
    SECTION_FILES=()

    # Stage 1: local audits overlap with port scan
    run_section_bg "system_info" collect_os_info
    run_section_bg "ssh" check_ssh_hardening
    run_section_bg "users" audit_users
    run_section_bg "perms" audit_file_permissions
    run_section_bg "services" audit_services
    run_section_bg "kernel" audit_kernel_hardening
    run_section_bg "updates" audit_updates

    # Foreground scan for progress visibility
    run_section "port_scan" run_port_scan
    run_section "service_detection" analyze_services

    # Stage 2: network checks in parallel
    run_section_bg "nikto" run_nikto
    run_section_bg "ssl" run_ssl_audit
    run_section_bg "dns" run_dns_recon
    run_section_bg "headers" check_http_headers
    run_section_bg "firewall" detect_firewall

    wait_sections
    append_sections
}

check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        die "This script must be run as root (sudo) for raw socket operations (nmap SYN scan, etc.)"
    fi
}

parse_args() {
    while [ $# -gt 0 ]; do
        case "$1" in
            -t|--target) TARGET="$2"; shift 2 ;;
            -o|--output) OUTPUT_DIR="$2"; shift 2 ;;
            -m|--mode)   MODE="$2"; shift 2 ;;
            -q|--quiet)  QUIET=true; shift ;;
            -p|--parallel) PARALLEL=true; shift ;;
            --ssl-timeout) SSL_TIMEOUT="$2"; shift 2 ;;
            -h|--help)   show_help ;;
            *) [ -z "$TARGET" ] && TARGET="$1" && shift || die "Unknown option: $1 (use -h for help)" ;;
        esac
    done

    [ -z "$TARGET" ] && die "No target specified. Use -t <IP|domain|URL>"
    TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
    local safe_name; safe_name="$(printf '%s' "$TARGET" | tr -Cd 'A-Za-z0-9._-')"
    [ -z "$safe_name" ] && safe_name="unknown"
    OUTPUT_DIR="${OUTPUT_DIR:-./audit-${safe_name}-${TIMESTAMP}}"
    OUTPUT_FILE="${OUTPUT_DIR}/audit-report.txt"

    if ! [[ "$SSL_TIMEOUT" =~ ^[0-9]+$ ]]; then
        die "Invalid --ssl-timeout value: $SSL_TIMEOUT (use seconds, 0 = no limit)"
    fi
}

# ── Dependency management ─────────────────────────────────────

DEPS_COMMON=(nmap curl wget openssl dnsutils jq)
DEPS_FULL=(nikto hydra gobuster testssl.sh)

pkg_manager() {
    if command -v apt-get &>/dev/null; then echo "apt"
    elif command -v dnf &>/dev/null; then echo "dnf"
    elif command -v yum &>/dev/null; then echo "yum"
    elif command -v zypper &>/dev/null; then echo "zypper"
    elif command -v pacman &>/dev/null; then echo "pacman"
    else echo "unknown"; fi
}

install_pkg() {
    local pm; pm="$(pkg_manager)"
    case "$pm" in
        apt)   DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" ;;
        dnf)   dnf install -y "$@" ;;
        yum)   yum install -y "$@" ;;
        zypper) zypper --non-interactive install "$@" ;;
        pacman) pacman -S --noconfirm "$@" ;;
        *)     warn "No supported package manager found — install manually: $*" ;;
    esac
}

check_deps() {
    info "Checking required dependencies..."
    local missing=()
    local all_deps=("${DEPS_COMMON[@]}")

    if [ "$MODE" = "full" ]; then
        all_deps+=("${DEPS_FULL[@]}")
    fi

    for dep in "${all_deps[@]}"; do
        if ! command -v "$dep" &>/dev/null; then
            missing+=("$dep")
        fi
    done

    # Special case: testssl.sh package name differs across distros
    if ! command -v testssl.sh &>/dev/null && ! command -v testssl &>/dev/null; then
        if [[ " ${missing[*]} " != *"testssl.sh"* ]]; then
            missing+=("testssl.sh")
        fi
    fi

    if [ ${#missing[@]} -gt 0 ]; then
        warn "Missing dependencies: ${missing[*]}"
        info "Attempting installation..."
        install_pkg "${missing[@]}" 2>/dev/null || {
            warn "Auto-install failed for some packages. You may need to install manually:"
            printf "  %s\n" "${missing[@]}"
        }
    else
        ok "All required dependencies are installed."
    fi
}

# ── OS & Environment Info ──────────────────────────────────────

collect_os_info() {
    write_section "SYSTEM INFORMATION"

    local os_name=""; local os_ver=""; local kernel=""; local arch=""
    [ -f /etc/os-release ] && . /etc/os-release && os_name="$NAME" os_ver="$VERSION_ID"
    kernel="$(uname -r)"
    arch="$(uname -m)"

    append_result "OS"  "${os_name:-unknown} ${os_ver:-unknown}"
    append_result "Kernel" "$kernel"
    append_result "Arch" "$arch"

    local uptime_s; uptime_s="$(uptime -p 2>/dev/null || echo 'unknown')"
    append_result "Uptime" "$uptime_s"

    info "System: ${os_name:-unknown} ${os_ver:-unknown}, kernel $kernel"
}

# ── Port Scanning ─────────────────────────────────────────────

run_port_scan() {
    write_section "PORT SCANNING"

    local tcp_label; local udp_label
    case "$MODE" in
        quick)   tcp_label="TCP scan (top 1000 ports)"   ;;
        stealth) tcp_label="TCP scan (stealth, top 2000)" ;;
        full)    tcp_label="TCP scan (full range + OS + service)" ;;
    esac

    local nmap_args=()
    case "$MODE" in
        quick)   nmap_args=(-sS -T4 --top-ports 1000 -oN /tmp/ssg_scan_tcp.txt "$TARGET") ;;
        stealth) nmap_args=(-sS -T2 --max-retries 1 --min-rate 50 -D RND:5 --top-ports 2000 -oN /tmp/ssg_scan_tcp.txt "$TARGET") ;;
        full)    nmap_args=(-sS -sV -sC -O -T4 -p- -oN /tmp/ssg_scan_tcp.txt "$TARGET") ;;
    esac

    if run_progress "$tcp_label" nmap "${nmap_args[@]}"; then
        cat /tmp/ssg_scan_tcp.txt >> "$OUTPUT_FILE"
        local open_ports; open_ports=$(grep -cE '^[0-9]+/(tcp|udp).*open' /tmp/ssg_scan_tcp.txt || true)
        append_result "Open Ports Found" "$open_ports"
        mapfile -t OPEN_PORTS < <(grep -E '^[0-9]+/tcp.*open' /tmp/ssg_scan_tcp.txt | awk -F/ '{print $1}')
    else
        warn "TCP port scan returned errors — check network / target."
        append_result "TCP Scan" "FAILED — target may be down or firewalled"
    fi

    if [ "$MODE" = "full" ]; then
        udp_label="UDP scan (top 200 ports)"
        run_progress "$udp_label" nmap -sU -T4 --top-ports 200 -oN /tmp/ssg_scan_udp.txt "$TARGET" || true
        cat /tmp/ssg_scan_udp.txt >> "$OUTPUT_FILE" 2>/dev/null || true
    fi
}

# ── Service Detection ─────────────────────────────────────────

analyze_services() {
    write_section "SERVICE & OS DETECTION"

    if [ ! -f /tmp/ssg_scan_tcp.txt ]; then
        append_result "Service Scan" "SKIPPED — no scan data"
        warn "No scan data available — skipping service analysis."
        return
    fi

    append_result "OS Guess" "$(grep 'Aggressive OS guesses' /tmp/ssg_scan_tcp.txt | head -1 | sed 's/Aggressive OS guesses: //' || echo 'unknown')"
    append_result "OS CPE"   "$(grep 'OS CPE:' /tmp/ssg_scan_tcp.txt | head -1 | sed 's/OS CPE: //' || echo 'none')"

    local services
    services=$(grep -E '^[0-9]+/tcp.*open' /tmp/ssg_scan_tcp.txt | awk '{print $1, $3, $4, $5}' || true)
    if [ -n "$services" ]; then
        append_result "Detected Services" ""
        while IFS= read -r line; do
            printf "    %s\n" "$line" >> "$OUTPUT_FILE"
        done <<< "$services"
    fi

    info "Service detection completed."
}

# ── Web Vulnerability Scan (Nikto) ────────────────────────────

run_nikto() {
    write_section "WEB VULNERABILITY SCAN (Nikto)"

    if ! command -v nikto &>/dev/null; then
        append_result "Nikto" "SKIPPED — not installed"
        warn "Nikto not installed — skipping web vulnerability scan."
        return
    fi

    local proto="http"
    # determine if HTTPS is likely open
    if [ -f /tmp/ssg_scan_tcp.txt ] && grep -Eq '^443/tcp.*open' /tmp/ssg_scan_tcp.txt; then
        proto="https"
    fi

    local target_url="${proto}://${TARGET}"
    local nikto_out="${OUTPUT_DIR}/nikto-scan.txt"

    if run_progress "Nikto vuln scan" nikto -h "$target_url" -Format txt -o "$nikto_out"; then
        if [ -f "$nikto_out" ]; then
            cat "$nikto_out" >> "$OUTPUT_FILE"
            local vulns; vulns=$(grep -c '^+' "$nikto_out" 2>/dev/null || echo 0)
            append_result "Nikto Findings" "$vulns items reported"
        fi
    else
        warn "Nikto scan finished with warnings."
        append_result "Nikto" "Completed with warnings — see nikto-scan.txt"
    fi
}

# ── SSL/TLS Audit ─────────────────────────────────────────────

run_ssl_audit() {
    write_section "SSL/TLS SECURITY AUDIT"

    local ssl_tool=""
    command -v testssl.sh &>/dev/null && ssl_tool="testssl.sh"
    command -v testssl &>/dev/null && ssl_tool="testssl"

    # fallback: use openssl if testssl unavailable
    if [ -z "$ssl_tool" ]; then
        warn "testssl.sh not installed — using openssl for basic SSL check."
        append_result "SSL Tool" "openssl (basic)"

        if echo | openssl s_client -connect "${TARGET}:443" -servername "$TARGET" 2>/dev/null | head -50 >> "$OUTPUT_FILE"; then
            local cert_info
            cert_info=$(echo | openssl s_client -connect "${TARGET}:443" -servername "$TARGET" 2>/dev/null | openssl x509 -noout -subject -dates 2>/dev/null || true)
            if [ -n "$cert_info" ]; then
                append_result "Certificate" "retrieved"
                printf "%s\n" "$cert_info" >> "$OUTPUT_FILE"
            else
                append_result "Certificate" "could not retrieve"
            fi
        else
            append_result "SSL Check" "FAILED — no TLS on port 443 or connection refused"
        fi
        return
    fi

    local ssl_out="${OUTPUT_DIR}/ssl-audit.txt"
    local ssl_cmd=("$ssl_tool" --htmlfile "$ssl_out" "$TARGET")

    if [ "$SSL_TIMEOUT" -gt 0 ]; then
        if command -v timeout &>/dev/null; then
            ssl_cmd=(timeout "${SSL_TIMEOUT}s" "${ssl_cmd[@]}")
        else
            warn "timeout not available — ignoring --ssl-timeout"
        fi
    fi

    if run_progress "SSL/TLS audit" "${ssl_cmd[@]}"; then
        append_result "testssl.sh" "Report saved to ssl-audit.txt"
    else
        local rc=$?
        if [ "$rc" -eq 124 ] && [ "$SSL_TIMEOUT" -gt 0 ]; then
            warn "testssl.sh timed out after ${SSL_TIMEOUT}s."
            append_result "testssl.sh" "Timed out after ${SSL_TIMEOUT}s"
        else
            warn "testssl.sh encountered issues."
            append_result "testssl.sh" "Completed with warnings"
        fi
    fi
}

# ── DNS Reconnaissance ────────────────────────────────────────

run_dns_recon() {
    write_section "DNS RECONNAISSANCE"

    local has_dig=false; command -v dig &>/dev/null && has_dig=true
    local has_host=false; command -v host &>/dev/null && has_host=true

    # skip if target is an IP (no DNS records to enumerate)
    if [[ "$TARGET" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        append_result "DNS Reverser" ""
        if $has_host; then
            host "$TARGET" >> "$OUTPUT_FILE" 2>/dev/null && append_result "PTR Record" "found" || append_result "PTR Record" "not found"
        fi
        return
    fi

    if ! $has_dig && ! $has_host; then
        append_result "DNS Enum" "SKIPPED — dnsutils not installed"
        warn "dnsutils missing — skipping DNS recon."
        return
    fi

    local domain="$TARGET"

    # A / AAAA
    if $has_dig; then
        info "Querying DNS records for $domain ..."

        append_result "A Records" ""
        dig +short A "$domain" >> "$OUTPUT_FILE" 2>/dev/null || append_result "  (A)" "query failed"

        append_result "AAAA Records" ""
        dig +short AAAA "$domain" >> "$OUTPUT_FILE" 2>/dev/null || append_result "  (AAAA)" "query failed"

        append_result "MX Records" ""
        dig +short MX "$domain" >> "$OUTPUT_FILE" 2>/dev/null || append_result "  (MX)" "query failed"

        append_result "NS Records" ""
        dig +short NS "$domain" >> "$OUTPUT_FILE" 2>/dev/null || append_result "  (NS)" "query failed"

        append_result "TXT Records" ""
        dig +short TXT "$domain" >> "$OUTPUT_FILE" 2>/dev/null || append_result "  (TXT)" "query failed"

        # DNS zone transfer attempt
        for ns in $(dig +short NS "$domain" 2>/dev/null); do
            local axfr_out
            axfr_out=$(dig axfr "$domain" "@$ns" 2>/dev/null)
            if echo "$axfr_out" | grep -q "Transfer failed"; then
                append_result "Zone Transfer" "Denied by $ns"
            elif [ -n "$axfr_out" ]; then
                append_result "ZONE TRANSFER" "VULNERABLE — $ns allows AXFR!"
                printf "%s\n" "$axfr_out" >> "$OUTPUT_FILE"
            fi
        done
    elif $has_host; then
        host -a "$domain" >> "$OUTPUT_FILE" 2>/dev/null
        append_result "DNS Records" "(retrieved via host -a)"
    fi

    ok "DNS reconnaissance completed."
}

# ── Firewall / WAF Detection ──────────────────────────────────

detect_firewall() {
    write_section "FIREWALL / WAF DETECTION"

    local fw_count=0
    if command -v iptables &>/dev/null; then
        local rules
        rules=$(iptables -L -n 2>/dev/null | tail -n +3 | head -1 || true)
        if [ -n "$rules" ] && [ "$rules" != "Chain INPUT (policy ACCEPT)" ]; then
            append_result "iptables" "Active — non-default policy"
            ((fw_count++))
        else
            append_result "iptables" "Inactive or default-ACCEPT"
        fi
    fi

    if command -v nft &>/dev/null; then
        local nft_rules
        nft_rules=$(nft list ruleset 2>/dev/null | head -5 || true)
        if [ -n "$nft_rules" ]; then
            append_result "nftables" "Active"
            ((fw_count++))
        else
            append_result "nftables" "No rules loaded"
        fi
    fi

    # nmap-based WAF detection
    if command -v nmap &>/dev/null; then
        local waf_detect
        waf_detect=$(nmap --script http-waf-detect -p 80,443 "$TARGET" 2>/dev/null | grep -iE '(waf|firewall|detected)' | head -3 || true)
        if [ -n "$waf_detect" ]; then
            append_result "WAF (nmap script)" "Possible WAF detected"
            printf "%s\n" "$waf_detect" >> "$OUTPUT_FILE"
        else
            append_result "WAF (nmap script)" "No obvious WAF detected"
        fi
    fi

    if [ "$fw_count" -gt 0 ]; then
        ok "Local firewall is active."
    else
        warn "No local firewall detected!"
        append_result "WARNING" "NO LOCAL FIREWALL RULES FOUND"
    fi
}

# ── SSH Hardening Check ───────────────────────────────────────

check_ssh_hardening() {
    write_section "SSH HARDENING CHECK"

    local sshd_config="/etc/ssh/sshd_config"
    if [ ! -f "$sshd_config" ]; then
        append_result "SSH Config" "Not found — is SSH installed?"
        return
    fi

    local checks=(
        "PermitRootLogin:no:Root login should be disabled"
        "PasswordAuthentication:no:Password auth should be disabled; use keys"
        "PubkeyAuthentication:yes:Public key authentication should be enabled"
        "ChallengeResponseAuthentication:no:Challenge-response should be disabled"
        "X11Forwarding:no:X11 forwarding should be disabled"
        "MaxAuthTries:<=3:Max authentication tries should be limited to 3"
        "Protocol:2:Only SSH protocol 2 should be used"
        "ClientAliveInterval:<=300:Client alive interval should be <= 300"
        "ClientAliveCountMax:<=2:Client alive count max should be <= 2"
    )

    for entry in "${checks[@]}"; do
        local key="${entry%%:*}"
        local expected="${entry#*:}"
        expected="${expected%%:*}"
        local msg="${entry##*:}"

        local actual
        actual=$(grep -E "^\s*${key}\s+" "$sshd_config" 2>/dev/null | awk '{print $2}' | head -1 || true)

        if [ -z "$actual" ]; then
            append_result "MISSING" "sshd_config: ${key} (recommended: ${expected})"
            continue
        fi

        # numeric comparison for ≤ expectations
        if [[ "$expected" == \<=\ * ]]; then
            local exp_num="${expected#<= }"
            local act_num="$actual"
            if [ "$act_num" -le "$exp_num" ] 2>/dev/null; then
                append_result "PASS" "${key} = ${actual}"
            else
                append_result "FAIL" "${key} = ${actual} (recommended: ${expected})"
            fi
        elif [ "$actual" = "$expected" ]; then
            append_result "PASS" "${key} = ${actual}"
        else
            append_result "FAIL" "${key} = ${actual} (recommended: ${expected})"
        fi
    done

    ok "SSH hardening checks completed."
}

# ── Password Policy & User Audit ──────────────────────────────

audit_users() {
    write_section "USER & PASSWORD POLICY AUDIT"

    # Users with UID 0 (should only be root)
    local root_users
    root_users=$(awk -F: '$3 == 0 { print $1 }' /etc/passwd 2>/dev/null)
    if [ "$(echo "$root_users" | wc -l)" -gt 1 ]; then
        append_result "WARNING" "Multiple UID 0 users: ${root_users}"
    else
        append_result "PASS" "Only root has UID 0"
    fi

    # Users with empty passwords
    local empty_pw_users
    empty_pw_users=$(awk -F: '($2 == "" || $2 == "!") { print $1 }' /etc/shadow 2>/dev/null || true)
    if [ -n "$empty_pw_users" ]; then
        append_result "FAIL" "Users with empty/no password: $(echo "$empty_pw_users" | tr '\n' ' ')"
    else
        append_result "PASS" "No users with empty passwords"
    fi

    # Password expiration policy
    local pass_max_days
    pass_max_days=$(grep -E '^PASS_MAX_DAYS' /etc/login.defs 2>/dev/null | awk '{print $2}' || echo '99999')
    if [ "$pass_max_days" -le 90 ] 2>/dev/null; then
        append_result "PASS" "PASS_MAX_DAYS = ${pass_max_days} (≤ 90)"
    else
        append_result "FAIL" "PASS_MAX_DAYS = ${pass_max_days} (should be ≤ 90)"
    fi

    local pass_min_days
    pass_min_days=$(grep -E '^PASS_MIN_DAYS' /etc/login.defs 2>/dev/null | awk '{print $2}' || echo '0')
    if [ "$pass_min_days" -ge 7 ] 2>/dev/null; then
        append_result "PASS" "PASS_MIN_DAYS = ${pass_min_days} (≥ 7)"
    else
        append_result "FAIL" "PASS_MIN_DAYS = ${pass_min_days} (should be ≥ 7)"
    fi

    local pass_warn_age
    pass_warn_age=$(grep -E '^PASS_WARN_AGE' /etc/login.defs 2>/dev/null | awk '{print $2}' || echo '0')
    if [ "$pass_warn_age" -ge 7 ] 2>/dev/null; then
        append_result "PASS" "PASS_WARN_AGE = ${pass_warn_age} (≥ 7)"
    else
        append_result "FAIL" "PASS_WARN_AGE = ${pass_warn_age} (should be ≥ 7)"
    fi

    ok "User audit completed."
}

# ── File Permissions Audit ────────────────────────────────────

audit_file_permissions() {
    write_section "FILE PERMISSION AUDIT"

    local issues=0

    # World-writable files in /etc
    local etc_ww
    etc_ww=$(find /etc -perm -o+w -type f 2>/dev/null | head -20)
    if [ -n "$etc_ww" ]; then
        append_result "WARNING" "World-writable files in /etc:"
        printf "%s\n" "$etc_ww" >> "$OUTPUT_FILE"
        ((issues++))
    fi

    # Check /etc/shadow permissions
    local shadow_perm
    shadow_perm=$(stat -c '%a' /etc/shadow 2>/dev/null || echo '000')
    if [ "$shadow_perm" = "600" ] || [ "$shadow_perm" = "640" ] || [ "$shadow_perm" = "000" ]; then
        append_result "PASS" "/etc/shadow permissions (${shadow_perm})"
    else
        append_result "FAIL" "/etc/shadow permissions (${shadow_perm}) — should be 600 or 640"
        ((issues++))
    fi

    # Check /etc/passwd permissions
    local passwd_perm
    passwd_perm=$(stat -c '%a' /etc/passwd 2>/dev/null || echo '000')
    if [ "$passwd_perm" = "644" ]; then
        append_result "PASS" "/etc/passwd permissions (${passwd_perm})"
    else
        append_result "FAIL" "/etc/passwd permissions (${passwd_perm}) — should be 644"
        ((issues++))
    fi

    # SUID/SGID files (potential privilege escalation vectors)
    local suid_files
    suid_files=$(find / -perm -4000 -type f 2>/dev/null | head -30)
    if [ -n "$suid_files" ]; then
        append_result "SUID Files" "(review for unnecessary SUID binaries)"
        printf "%s\n" "$suid_files" >> "$OUTPUT_FILE"
    fi

    if [ "$issues" -eq 0 ]; then
        append_result "File Permissions" "No major issues found"
    fi

    ok "File permission audit completed."
}

# ── Running Services Audit ────────────────────────────────────

audit_services() {
    write_section "RUNNING SERVICES AUDIT"

    local services
    if command -v systemctl &>/dev/null; then
        services=$(systemctl list-units --type=service --state=running --no-pager --no-legend 2>/dev/null | awk '{print $1}' | head -40 || true)
    elif command -v service &>/dev/null; then
        services=$(service --status-all 2>/dev/null | grep -E '^\s*\[ \+ \]' | awk '{print $NF}' | head -40 || true)
    else
        append_result "Services" "Cannot enumerate (no systemd/sysvinit)"
        return
    fi

    if [ -z "$services" ]; then
        append_result "Services" "No running services detected (unexpected)"
        return
    fi

    append_result "Running Services" ""
    while IFS= read -r svc; do
        [ -z "$svc" ] && continue
        printf "    - %s\n" "$svc" >> "$OUTPUT_FILE"
    done <<< "$services"

    # Flag unnecessary / risky services
    local risky=(telnet rsh rlogin rexec ftp tftp vnc x11)
    for r in "${risky[@]}"; do
        if echo "$services" | grep -qi "$r"; then
            append_result "WARNING" "Risky service running: ${r}"
        fi
    done

    ok "Service audit completed."
}

# ── Kernel / Sysctl Hardening ─────────────────────────────────

audit_kernel_hardening() {
    write_section "KERNEL HARDENING (sysctl)"

    local checks=(
        "net.ipv4.ip_forward:=0:IP forwarding should be disabled (unless router)"
        "net.ipv4.conf.all.rp_filter:=1:Reverse path filtering should be enabled"
        "net.ipv4.conf.default.rp_filter:=1:Default rp_filter should be enabled"
        "net.ipv4.tcp_syncookies:=1:SYN cookies should be enabled"
        "net.ipv4.icmp_echo_ignore_broadcasts:=1:Broadcast echo should be ignored"
        "net.ipv4.conf.all.accept_source_route:=0:Source routing should be disabled"
        "net.ipv4.conf.default.accept_source_route:=0:Default source routing disabled"
        "net.ipv4.conf.all.accept_redirects:=0:ICMP redirects should be disabled"
        "net.ipv4.conf.default.accept_redirects:=0:Default ICMP redirects disabled"
        "net.ipv4.conf.all.secure_redirects:=0:Secure redirects should be disabled"
        "net.ipv4.conf.default.secure_redirects:=0:Default secure redirects disabled"
        "net.ipv4.conf.all.log_martians:=1:Martian packets should be logged"
        "kernel.randomize_va_space:=2:ASLR should be set to 2 (full)"
        "kernel.sysrq:=0:Magic SysRq should be disabled (0)"
    )

    for entry in "${checks[@]}"; do
        local key="${entry%%:=*}"
        local rest="${entry#*:=}"
        local expected="${rest%%:*}"
        local msg="${rest#*:}"

        local actual
        actual="$(sysctl -n "$key" 2>/dev/null || echo 'NOT SET')"

        if [ "$actual" = "$expected" ]; then
            append_result "PASS" "${key} = ${actual}"
        else
            append_result "FAIL" "${key} = ${actual} (expected ${expected}) — ${msg}"
        fi
    done

    ok "Kernel hardening checks completed."
}

# ── Package Updates Audit ─────────────────────────────────────

audit_updates() {
    write_section "SYSTEM UPDATE AUDIT"

    local pm; pm="$(pkg_manager)"
    local updates=0

    case "$pm" in
        apt)
            apt-get update -qq 2>/dev/null || true
            updates=$(apt-get --just-print upgrade 2>/dev/null | grep -c '^Inst' || echo 0)
            ;;
        dnf|yum)
            updates=$(dnf check-update -q 2>/dev/null | wc -l || echo 0)
            ;;
        zypper)
            updates=$(zypper list-updates 2>/dev/null | grep -c '|' || echo 0)
            ;;
        pacman)
            updates=$(pacman -Qu 2>/dev/null | wc -l || echo 0)
            ;;
        *)
            append_result "Updates" "Cannot check (unsupported package manager)"
            return
            ;;
    esac

    if [ "$updates" -eq 0 ]; then
        append_result "PASS" "System is up to date (0 pending updates)"
        ok "System is up to date."
    else
        append_result "WARNING" "${updates} pending security/package updates"
        warn "${updates} pending updates."
    fi
}

# ── HTTP Security Headers Check ───────────────────────────────

check_http_headers() {
    write_section "HTTP SECURITY HEADERS"

    local url="http://${TARGET}"
    # try HTTPS first if available
    if [ -f /tmp/ssg_scan_tcp.txt ] && grep -Eq '^443/tcp.*open' /tmp/ssg_scan_tcp.txt; then
        url="https://${TARGET}"
    fi

    local headers
    headers=$(curl -sI --max-time 10 "$url" 2>/dev/null || true)

    if [ -z "$headers" ]; then
        append_result "HTTP Headers" "Could not fetch headers from ${url}"
        warn "Cannot reach ${url} — skipping header checks."
        return
    fi

    printf "Headers from %s:\n%s\n\n" "$url" "$headers" >> "$OUTPUT_FILE"

    local header_checks=(
        "Strict-Transport-Security:HSTS should be set (max-age ≥ 31536000)"
        "Content-Security-Policy:CSP should be set to prevent XSS"
        "X-Frame-Options:DENY:X-Frame-Options should be DENY or SAMEORIGIN"
        "X-Content-Type-Options:nosniff:X-Content-Type-Options should be 'nosniff'"
        "Referrer-Policy:Referrer-Policy should be strict"
        "Permissions-Policy:Permissions-Policy should restrict features"
    )

    for entry in "${header_checks[@]}"; do
        local hdr="${entry%%:*}"
        local remaining="${entry#*:}"
        local expected_val=""
        local msg="$remaining"

        # check if there's a specific expected value (hdr:expected:msg)
        if [[ "$remaining" == *:* ]]; then
            expected_val="${remaining%%:*}"
            msg="${remaining#*:}"
        fi

        local found
        found=$(echo "$headers" | grep -i "^${hdr}:" || true)

        if [ -n "$found" ]; then
            local val; val=$(echo "$found" | sed "s/^${hdr}://I" | head -1 | xargs)
            if [ -n "$expected_val" ]; then
                # case-insensitive contains check
                if echo "$val" | grep -qi "$expected_val"; then
                    append_result "PASS" "${hdr}: ${val}"
                else
                    append_result "PARTIAL" "${hdr}: ${val} (expected '${expected_val}')"
                fi
            else
                append_result "PASS" "${hdr}: ${val}"
            fi
        else
            append_result "MISSING" "${hdr} — ${msg}"
        fi
    done

    ok "HTTP security headers check completed."
}

# ── Generate Security Score & Recommendations ────────────────

generate_recommendations() {
    write_section "SECURITY SCORE & RECOMMENDATIONS"

    local total=0 passed=0 failed=0 missing=0 warnings=0

    # Count results from the report
    while IFS= read -r line; do
        case "$line" in
            *'[PASS]'*)  ((passed++))  ;;
            *'[FAIL]'*)  ((failed++))  ;;
            *'[MISSING]'*) ((missing++)) ;;
            *'[WARNING]'*) ((warnings++)) ;;
            *'[PARTIAL]'*) ((warnings++)) ;;
        esac
    done < <(grep -E '^\s+\[(PASS|FAIL|MISSING|WARNING|PARTIAL)\]' "$OUTPUT_FILE" || true)

    total=$((passed + failed + warnings + missing))

    local score=100
    [ "$total" -gt 0 ] && score=$(( (passed * 100) / total ))

    # Penalty for critical failures
    local critical_failures
    critical_failures=$(grep -c 'NO LOCAL FIREWALL' "$OUTPUT_FILE" 2>/dev/null || echo 0)
    critical_failures=$((critical_failures + $(grep -c 'Multiple UID 0' "$OUTPUT_FILE" 2>/dev/null || echo 0)))
    critical_failures=$((critical_failures + $(grep -c 'empty.*password' "$OUTPUT_FILE" 2>/dev/null || echo 0)))
    score=$((score - critical_failures * 10))
    [ "$score" -lt 0 ] && score=0

    printf "  Security Score: %d/100\n" "$score" >> "$OUTPUT_FILE"
    printf "  Passed: %d | Failed: %d | Warnings: %d | Missing: %d\n\n" "$passed" "$failed" "$warnings" "$missing" >> "$OUTPUT_FILE"

    # ── Recommendations ──
    printf "  ╔═════════════════════════════════════════════════════════╗\n" >> "$OUTPUT_FILE"
    printf "  ║          MILITARY-GRADE SECURITY RECOMMENDATIONS       ║\n" >> "$OUTPUT_FILE"
    printf "  ╚═════════════════════════════════════════════════════════╝\n\n" >> "$OUTPUT_FILE"

    local recs=()
    recs+=("1. FIREWALL:  Configure nftables or iptables with default-DROP policy. Only allow necessary ports.")
    recs+=("2. SSH:       Disable root login, password auth, and protocol 1. Use ed25519 keys only.")
    recs+=("3. KERNEL:    Enforce sysctl hardening: ASLR, rp_filter, disable source-routing & redirects.")
    recs+=("4. AUDITING:  Install and configure auditd (audit.rules) for full system call logging.")
    recs+=("5. SELINUX:   Enable SELinux (enforcing) or AppArmor. Do not run in permissive/complain mode.")
    recs+=("6. UPDATES:   Enable automatic security updates. Unattended-upgrades (apt) or dnf-automatic.")
    recs+=("7. PASSWORD:  Enforce strong password policy: min length 14, complexity, max age ≤ 90 days.")
    recs+=("8. MFA:       Implement multi-factor authentication for all administrative access.")
    recs+=("9. LOGGING:   Ship logs to a remote SIEM (Wazuh, ELK, or Splunk). Never store locally only.")
    recs+=("10. NETWORK:  Deploy IDS/IPS (Snort/Suricata). Segment network with VLANs. Use a DMZ.")
    recs+=("11. TLS:      Enforce TLS 1.3 only. Disable TLS 1.0/1.1. Use strong ciphers (ECDHE+AES-GCM).")
    recs+=("12. ACCESS:   Implement RBAC with minimal privileges. Regularly review user accounts.")
    recs+=("13. FILE:     Set sticky bit on /tmp. Remove SUID/SGID from unnecessary binaries.")
    recs+=("14. BACKUP:   3-2-1 backup strategy. Encrypt backups at rest and in transit (age/gpg).")
    recs+=("15. MONITOR:  Deploy file integrity monitoring (AIDE/Tripwire) on critical binaries.")
    recs+=("16. WAF:      Use a Web Application Firewall (ModSecurity, Cloudflare, AWS WAF).")
    recs+=("17. DNS:      Enable DNSSEC. Use DNS-over-TLS (DoT) or DNS-over-HTTPS (DoH) for resolvers.")
    recs+=("18. RATE:     Implement rate-limiting at the edge (nginx limit_req, iptables hashlimit).")
    recs+=("19. PORTS:    Close all unused ports. Use fail2ban for aggressive port-scan detection.")
    recs+=("20. PHYSICAL: Ensure BIOS/UEFI password, secure boot, disk encryption (LUKS), and TPM 2.0.")

    for r in "${recs[@]}"; do
        printf "  %s\n" "$r" >> "$OUTPUT_FILE"
    done

    printf "\n  ───────────────────────────────────────────────────────\n" >> "$OUTPUT_FILE"
    if [ "$score" -ge 90 ]; then
        printf "  STATUS: EXCELLENT — Minimal improvements needed.\n" >> "$OUTPUT_FILE"
    elif [ "$score" -ge 70 ]; then
        printf "  STATUS: MODERATE — Address failed items and warnings.\n" >> "$OUTPUT_FILE"
    else
        printf "  STATUS: CRITICAL — Immediate remediation required.\n" >> "$OUTPUT_FILE"
    fi
    printf "  ───────────────────────────────────────────────────────\n" >> "$OUTPUT_FILE"
}

# ── Summary ───────────────────────────────────────────────────

print_summary() {
    local score
    score=$(grep 'Security Score' "$OUTPUT_FILE" 2>/dev/null | awk '{print $3}' || echo 'N/A')

    printf "\n%s────────────────────────────────────────────────%s\n" "$BOLD" "$RESET"
    printf "%s  SECURITY AUDIT COMPLETE%s\n" "$GREEN" "$RESET"
    printf "  Target:    %s\n" "$TARGET"
    printf "  Output:    %s\n" "$OUTPUT_FILE"
    printf "  Score:     %s\n" "$score"
    printf "  Mode:      %s\n" "$MODE"
    printf "%s────────────────────────────────────────────────%s\n" "$BOLD" "$RESET"
}

# ── Main ──────────────────────────────────────────────────────

main() {
    printf "%s\n" "╔════════════════════════════════════════════════════════╗"
    printf "║     SERVER HARDENING & SECURITY AUDIT SCRIPT       ║"
    printf "\n╚════════════════════════════════════════════════════════╝\n"

    parse_args "$@"
    check_root

    mkdir -p "$OUTPUT_DIR"

    printf "Security Audit Report\n" > "$OUTPUT_FILE"
    printf "Generated: %s\n" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$OUTPUT_FILE"
    printf "Target:    %s\n" "$TARGET" >> "$OUTPUT_FILE"
    printf "Mode:      %s\n\n" "$MODE" >> "$OUTPUT_FILE"

    info "Auditing target: $TARGET (mode: $MODE)"
    info "Output directory: $OUTPUT_DIR"

    check_deps
    if [ "$PARALLEL" = true ]; then
        run_parallel_sections
    else
        collect_os_info
        run_port_scan
        analyze_services
        run_nikto
        run_ssl_audit
        run_dns_recon
        detect_firewall
        check_ssh_hardening
        audit_users
        audit_file_permissions
        audit_services
        audit_kernel_hardening
        audit_updates
        check_http_headers
    fi
    generate_recommendations

    print_summary

    info "Full report saved to: $OUTPUT_FILE"
}

main "$@"
