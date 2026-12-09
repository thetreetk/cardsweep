<p align="center"><img src="docs/icon.png" width="640" alt="CardSweep icon (sparkle and eject versions) next to Image Capture and Preview"></p>

# CardSweep

A tiny macOS menu bar app that removes the hidden files macOS leaves on an SD card or USB stick, then ejects it.
Made for cards that go into machines that choke on Mac files (for example a SAM unit's update card).

Native AppKit, no packages. While idle it uses about 16 MB of memory and 0% CPU: it waits for macOS's mount notifications
and does no polling. The menu bar icon fills in when a card is plugged in.

<p align="center"><img src="docs/dialogs.png" width="720" alt="CardSweep dialogs: review, done, not ejected"></p>

## Install
```sh
brew install thetreetk/tap/cardsweep
brew services start cardsweep      # runs it now and at every login
```
The first time, macOS asks whether CardSweep may access files on a removable volume: click **Allow**.

## Use
1. Plug in the card. The SD card icon in the menu bar fills in.
2. Click the icon, then the card's name (or **Choose Folder or Drive…** for any folder).
3. Check the list and press **Remove**. With **Eject the card when done** ticked, it ejects the card and tells you when you can take it out.

## What it removes
Only these, anywhere inside the chosen card or folder:

| Name | What it is |
|---|---|
| `._*` | AppleDouble "shadow" files (Finder metadata for every file copied from a Mac) |
| `.DS_Store` | Finder folder settings |
| `.Spotlight-V100` | Spotlight index |
| `.Trashes` | the card's Trash |
| `.fseventsd` | file-change log |

Everything else is left alone. `update_file.tar` is never removed, the card is never formatted, symlinks are not followed and nothing
outside the chosen folder is touched. It refuses to clean `/`, system folders or your home folder. Files are deleted, not moved to the
Trash (the Trash would put them back on the card in `.Trashes`).

## Command line
```sh
cardsweep --scan  /Volumes/CARD          # list what would be removed
cardsweep --clean /Volumes/CARD          # remove it
cardsweep --clean-eject /Volumes/CARD    # remove it and eject
```

## Build and test
```sh
./build.sh                    # build/CardSweep.app and the release tarball (needs the Xcode command line tools)
./test.sh                     # cleans and ejects a throwaway FAT32 disk image, checks what is left, prints PASS
python3 icon/layers.py        # regenerate the icon layers; open icon/CardSweep.icon in Icon Composer to check
swiftc CardSweep.swift snapshot/main.swift -o /tmp/snap && /tmp/snap docs/shots   # draw the dialogs to PNG
```
`scan` lists folders with `readdir`: on FAT/exFAT cards `FileManager` hides `._` files and would miss them.

## Remove
```sh
brew services stop cardsweep
brew uninstall cardsweep
```
It keeps no settings or data.

## MCP server

`cardsweep mcp` runs an MCP server over stdio. It's named `drives`, after what it works on. Its tools are raw actions on removable drives:

| Tool | What it does |
|---|---|
| `drives_list` | Lists the SD cards and USB sticks that are plugged in: path, device, size and format |
| `drives_find_hidden` | Lists the macOS hidden files on a drive. Read-only |
| `drives_remove_hidden` | Deletes them. Never touches `update_file.tar` or real files |
| `drives_unmount` / `drives_mount` | Takes a drive offline and brings it back, without unplugging it |
| `drives_eject` | Ejects the drive and powers it off. It has to be replugged to come back |

It only works on paths under `/Volumes`. Anything that changes a drive is off unless `CARDSWEEP_ALLOW_CLEAN=1` is set.

```json
{ "mcpServers": { "drives": { "command": "/opt/homebrew/bin/cardsweep", "args": ["mcp"], "env": { "CARDSWEEP_ALLOW_CLEAN": "1" } } } }
```
