# Linux Renaming Tool

Rename files in the current directory to a consistent prefix with sequential numbering, while preserving file extensions.

## Install (global)

Run the repo installer in [linux-tools/install.sh](linux-tools/install.sh):

```bash
./install.sh            # copy by default
./install.sh --link     # use symlinks for development
./install.sh --select   # choose tools interactively
./install.sh --tools "3"    # install only this tool
source ~/.bashrc  # or ~/.zshrc
```

After install, `rename <prefix>` is available in every new shell.

## Uninstall (global)

```bash
./uninstall.sh
./uninstall.sh --select
./uninstall.sh --tools "3"
source ~/.bashrc  # or ~/.zshrc
```

## Usage

```bash
# Source the function and run it
source rename.sh
rename photos

# Optional install (adds a source line to your shell rc file)
./rename.sh install
source ~/.bashrc  # or ~/.zshrc
rename photos
```

## Notes

- Only regular files are renamed (directories are skipped).
- Renames are done in shell glob order.
- Results look like `photos-1.jpg`, `photos-2.png`, ...
