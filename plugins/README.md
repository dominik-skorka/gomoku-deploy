# Plug-ins for the Python server

Docker Compose mounts this directory at `/plugins` while it builds the Python
image.  Put a plug-in package here (a directory with a `pyproject.toml`) and
name it in `GOMOKU_PLUGINS`:

```bash
export COMPOSE_FILE=compose.yaml:compose.build.yaml
GOMOKU_PLUGINS=/plugins/my-brain docker compose up -d --build api
```

The published image has no plug-ins, so this builds the server from source
([README](../README.md#build-from-source)).

`GOMOKU_PLUGINS_DIR` selects another directory.  The example of `gomoku`:

```bash
GOMOKU_PLUGINS_DIR=../gomoku/examples GOMOKU_PLUGINS=/plugins/greedy-brain docker compose up -d --build api
```

How to write one, and how to install one from a Git repository:
[WRITING_A_BRAIN.md](https://github.com/dominik-skorka/gomoku/blob/master/docs/WRITING_A_BRAIN.md).
