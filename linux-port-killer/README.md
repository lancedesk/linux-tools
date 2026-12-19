# Linux Port Killer

Stop whatever process is listening on a TCP port.

## Install (global)

Run the repo installer in [linux-tools/install.sh](../install.sh):

```bash
./install.sh            # copy by default
./install.sh --link     # use symlinks for development
./install.sh --select   # choose tools interactively
./install.sh --tools "5"    # install only this tool
source ~/.bashrc  # or ~/.zshrc
```

After install, `killport` is available in any shell (via `~/.local/bin`).

## Uninstall (global)

```bash
./uninstall.sh
./uninstall.sh --select
./uninstall.sh --tools "5"
source ~/.bashrc  # or ~/.zshrc
```

## Usage

```bash
# Stop whatever is listening on port 3000
killport 3000

# Show usage
./killport.sh --help
```

The script sends `SIGTERM` first and waits briefly before falling back to
`SIGKILL`. If the listener belongs to another user, it retries with `sudo`.

## Requirements

- **fuser** (from `psmisc`), e.g. `sudo apt install psmisc`
- **ss** (from `iproute2`) is used when available to verify the port is free

## Notes

- Only valid TCP ports (1-65535) are accepted.
- Prints the PIDs and command lines of the processes it stops.
- Works as a standalone command; no shell rc sourcing is required beyond
  having `~/.local/bin` on `PATH`.
