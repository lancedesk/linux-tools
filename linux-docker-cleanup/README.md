# Linux Docker Cleanup

Free disk space left by unused Docker data — especially dangling `<none>` images left behind after rebuilds.

## Install (global)

Run the repo installer in [linux-tools/install.sh](../install.sh):

```bash
./install.sh            # copy by default
./install.sh --link     # use symlinks for development
./install.sh --select   # choose tools interactively
./install.sh --tools "4"    # install only this tool
source ~/.bashrc  # or ~/.zshrc
```

After install, `docker-cleanup` is available in any shell (via `~/.local/bin`).

## Uninstall (global)

```bash
./uninstall.sh
./uninstall.sh --select
./uninstall.sh --tools "4"
source ~/.bashrc  # or ~/.zshrc
```

## Usage

```bash
# Safe default: remove dangling <none> images only
docker-cleanup
./docker-cleanup.sh

# Also remove unused images, stopped containers, unused networks (keeps volumes)
docker-cleanup --all

# Same as --all, plus unused volumes
docker-cleanup --deep

docker-cleanup --help
```

## What `<none>` means

When you rebuild an image with the same name:tag, Docker points that tag at the new image and the previous one loses its name. Those orphaned layers show up as `REPOSITORY=<none> TAG=<none>` ("dangling" images). They are safe to delete if no container still references them.

## Modes

| Mode | What it removes |
|------|-----------------|
| *(default)* | Dangling images only (`docker image prune`) |
| `--all` | Unused images, stopped containers, unused networks (volumes kept) |
| `--deep` | Same as `--all`, **plus unused volumes** |

`--deep` will delete unused named volumes. Only use it if you are sure those volumes are disposable.

## Requirements

- **docker** available in `PATH`

## Notes

- Prints Docker disk usage before and after so you can see what was freed.
- Named/tagged images you still use are kept in the default mode.
