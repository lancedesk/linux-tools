# Server Hardening & Security Audit Script

A comprehensive, multi-layer security auditing tool for Linux servers.  
Designed to assess configurations, discover vulnerabilities, and produce actionable recommendations aligned with military-grade security standards (CIS, NIST, DISA STIG).

---

## Quick Start

```bash
sudo ./server-hardening.sh <target>
```

**Examples:**

```bash
# Full audit of a domain
sudo ./server-hardening.sh example.com

# Stealth scan of an IP with custom output directory
sudo ./server-hardening.sh 192.168.1.1 -m stealth -o ~/reports/audit1

# Quick scan (top 1000 ports only)
sudo ./server-hardening.sh 10.0.0.5 -m quick
```

---

## Install (global)

Run the repo installer in [linux-tools/install.sh](linux-tools/install.sh):

```bash
./install.sh            # copy by default
./install.sh --link     # use symlinks for development
./install.sh --select   # choose tools interactively
./install.sh --tools "2"    # install only this tool
source ~/.bashrc  # or ~/.zshrc
```

After install, you can run `server-hardening` from any directory.

---

## Uninstall (global)

```bash
./uninstall.sh
./uninstall.sh --select
./uninstall.sh --tools "2"
source ~/.bashrc  # or ~/.zshrc
```

---

## Requirements

- **Root/sudo access** — required for raw socket operations (SYN scans), reading system configs, and installing packages
- **Bash 4+** — for associative arrays used in kernel checks
- **Internet connectivity** — for dependency installation and external target scanning

### Optional Dependencies (auto-installed when missing)

| Dependency     | Used For                                       |
|----------------|------------------------------------------------|
| nmap           | Port scanning, service detection, OS fingerprinting, WAF detection |
| curl           | HTTP header retrieval                          |
| wget           | Fallback downloads                             |
| openssl        | SSL/TLS certificate inspection                 |
| dnsutils       | DNS reconnaissance (dig, host, nslookup)       |
| jq             | JSON parsing (extensibility)                   |
| nikto          | Web server vulnerability scanning              |
| hydra          | Brute-force attack simulation (future use)     |
| gobuster       | Directory/file enumeration                     |
| testssl.sh     | Deep SSL/TLS protocol and cipher audit         |

The script will attempt to install missing packages using the system's package manager (apt, dnf, yum, zypper, or pacman).

---

## Usage

```
Usage: sudo ./server-hardening.sh <target> [options]
   or: sudo ./server-hardening.sh -t <target> [options]

Required:
  <target>                     IP address, domain, or URL to audit
  -t, --target <IP|domain|URL>   Same as positional argument

Options:
  -o, --output <dir>             Output directory (default: ./audit-<target>-<timestamp>)
  -m, --mode <mode>              Scan mode: quick, full, stealth (default: full)
  -q, --quiet                    Suppress verbose output
  -h, --help                     Show this help message
```

### Scan Modes

| Mode      | Description                                                                 |
|-----------|-----------------------------------------------------------------------------|
| **quick**   | SYN scan on top 1000 ports, basic version detection. Fast (~1-3 min).     |
| **full**    | Full TCP port range, service + OS detection, UDP scan (top 200), all plugins active. Comprehensive (~10-30 min). |
| **stealth** | SYN scan with decoys (RND:5), slow rate (T2), minimal retries. Evasion-focused (~5-10 min). |

### Progress Display

During long-running operations (port scans, vulnerability scans, SSL audits), the script shows a live progress line:

```
[ 12.34%] [00:01:23] TCP scan (full range + OS + service) \
[ 45.67%] [00:05:10] TCP scan (full range + OS + service) |
[  OK   ] [00:11:45] TCP scan (full range + OS + service)
```

- **Percentage** — parsed from nmap's progress output (shows `----` for commands without % reporting)
- **Elapsed time** — `[HH:MM:SS]` running clock
- **Label** — current operation description
- **Spinner** — visual indicator that the process is alive
- **Result** — `[ OK ]` or `[ FAIL ]` on completion with total elapsed time

---

## What It Does

### 1. Dependency Check & Installation
- Verifies all required tools are present
- Auto-installs missing packages via the native package manager
- Gracefully skips tools that cannot be installed

### 2. System Information Collection
- OS name, version, kernel, architecture
- Uptime

### 3. Port Scanning (nmap)
- **TCP scan**: full, top-1000, or stealth scan depending on mode
- **UDP scan** (full mode only): top 200 UDP ports
- Open ports parsed and stored for subsequent service analysis

### 4. Service & OS Detection
- Extracts OS guesses and CPE identifiers from nmap output
- Lists all detected services with versions

### 5. Web Vulnerability Scan (Nikto)
- HTTP/HTTPS detection (auto-detects TLS from port scan)
- Runs Nikto against the target web server
- Saves findings to `nikto-scan.txt` and embeds into report

### 6. SSL/TLS Security Audit
- Uses **testssl.sh** for deep TLS protocol/cipher audit (if installed)
- Falls back to **openssl** for basic certificate inspection
- Checks certificate subject, validity dates, cipher negotiation

### 7. DNS Reconnaissance
- Resolves A, AAAA, MX, NS, TXT records
- Attempts **DNS zone transfer (AXFR)** against each nameserver
- Performs reverse PTR lookup for IP targets

### 8. Firewall / WAF Detection
- Checks local `iptables` and `nftables` rules
- Runs nmap `http-waf-detect` script to identify Web Application Firewalls
- Flags systems with no active firewall

### 9. SSH Hardening Check
- Validates `/etc/ssh/sshd_config` against 9 critical settings:
  - PermitRootLogin, PasswordAuthentication, PubkeyAuthentication
  - ChallengeResponseAuthentication, X11Forwarding, MaxAuthTries
  - Protocol, ClientAliveInterval, ClientAliveCountMax

### 10. User & Password Policy Audit
- Flags multiple UID 0 users
- Detects accounts with empty/no passwords
- Validates `PASS_MAX_DAYS`, `PASS_MIN_DAYS`, `PASS_WARN_AGE` against CIS benchmarks

### 11. File Permission Audit
- Finds world-writable files in `/etc`
- Checks `/etc/shadow` and `/etc/passwd` permissions
- Lists all SUID binaries for manual review

### 12. Running Services Audit
- Enumerates all running systemd or sysvinit services
- Flags risky services: telnet, rsh, ftp, tftp, vnc, X11

### 13. Kernel Hardening (sysctl)
- Validates 13 critical kernel parameters:
  - IP forwarding, reverse path filtering, SYN cookies, ICMP broadcast ignore
  - Source routing, redirects, martian logging
  - ASLR, SysRq

### 14. System Update Audit
- Checks for pending security/package updates
- Supports apt, dnf, yum, zypper, pacman

### 15. HTTP Security Headers Check
- Fetches response headers via `curl -sI`
- Validates: HSTS, CSP, X-Frame-Options, X-Content-Type-Options, Referrer-Policy, Permissions-Policy

### 16. Security Scoring & Recommendations
- Calculates a **security score (0–100)** based on pass/fail/warning ratio
- Applies penalty for critical failures (no firewall, multiple UID 0, empty passwords)
- Generates **20 military-grade security recommendations** covering:
  - Firewall, SSH, kernel, SELinux, auditing, updates, MFA, logging
  - IDS/IPS, TLS, RBAC, backups, file integrity, WAF, DNSSEC, rate-limiting

---

## Output

```
./audit-<target>-<timestamp>/
├── audit-report.txt       # Full consolidated report
├── nikto-scan.txt         # Nikto raw output (if run)
└── ssl-audit.txt           # testssl.sh raw output (if run)
```

The `audit-report.txt` includes:
- Timestamp and target information
- Results for every scan module
- Security score with passed/failed/warning/missing counts
- Color-coded PASS / FAIL / WARNING / MISSING markers
- Detailed recommendations

### Result Markers

| Marker    | Meaning                                     |
|-----------|---------------------------------------------|
| `[PASS]`    | Check passed — configuration is secure      |
| `[FAIL]`    | Check failed — immediate action required    |
| `[WARNING]` | Non-critical issue or partial compliance    |
| `[MISSING]` | Recommended setting or tool not found       |
| `[PARTIAL]` | Header/setting present but not optimal       |

---

## Security Level Targets

The script benchmarks against:

- **CIS Benchmarks** (Center for Internet Security)
- **NIST 800-53** (Moderate/High baselines)
- **DISA STIG** (Defense Information Systems Agency Security Technical Implementation Guide)
- **BSI Grundschutz** (Germany's federal IT security standards)

A score of **90+** indicates alignment with these standards.  
A score **below 70** indicates critical remediation is needed.

---

## Important Notes

1. **Destructive Testing**: This script is **read-only** — it does not modify any system configuration. All checks are observational.
2. **Network Impact**: Port scans and vulnerability scans generate network traffic. Use `stealth` mode if detection avoidance is required.
3. **False Positives**: Some WAF/firewall detections may produce false positives. Always verify manually.
4. **Time**: Full mode can take 10–30+ minutes depending on target responsiveness and network conditions.
5. **Firewalls**: The target's firewall will affect scan results. External targets may return different results than local scans.
6. **Permissions**: Some checks (e.g., reading `/etc/shadow`) require root. Non-root execution will skip those checks.

---

## Extending the Script

To add new audit modules:

1. Write a function `run_my_check()` following existing patterns
2. Use `write_section()`, `append_result()`, `info()`, `ok()`, `warn()`, `fail()`
3. Call your function from `main()` before `generate_recommendations`

---

## License

MIT — use freely, modify freely, share freely.
