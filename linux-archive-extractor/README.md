# Linux Archive Extractor

Batch-extract .zip and .rar files in the current directory, with an optional renaming mode that puts each archive into its own numbered folder.

## Install (global)

Run the repo installer in [linux-tools/install.sh](linux-tools/install.sh):

```bash
./install.sh            # copy by default
./install.sh --link     # use symlinks for development
./install.sh --select   # choose tools interactively
./install.sh --tools "1"    # install only this tool
source ~/.bashrc  # or ~/.zshrc
```

After install:

- `extract` is available in any shell
- `ext` is available as a shell function after you source your rc file

## Uninstall (global)

```bash
./uninstall.sh
./uninstall.sh --select
./uninstall.sh --tools "1"
source ~/.bashrc  # or ~/.zshrc
```

## Usage

```bash
# Run directly
./extract.sh
./extract.sh ext myfiles

# Or source the function
source extract.sh
extract
extract ext myfiles

# Shortcut when sourced
ext myfiles
```

## Requirements

- **unzip** for .zip files
- **unrar** for .rar files

If a required tool is missing, the script skips that archive and prints a hint to install the dependency.

## Notes

- Default mode extracts into the current directory.
- Rename mode extracts into folders like `myfiles-1`, `myfiles-2`, ...
