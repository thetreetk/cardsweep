# Changelog

## 1.1.0 - 2026-12-09
- The MCP server is now named `drives`, with raw tools: `drives_list`, `drives_find_hidden`, `drives_remove_hidden`, `drives_unmount`, `drives_mount`, `drives_eject`.

## 1.0.0
### Added
- Menu bar app with its own icon: the icon fills in when a card is plugged in; pick it, review, Remove, eject.
- Removes `._*`, `.DS_Store`, `.Spotlight-V100`, `.Trashes`, `.fseventsd`; never touches `update_file.tar`.
- Command line: `--scan`, `--clean`, `--clean-eject`, `--version`.
