# Dux Files (dfiles)

![Dux Files browsing Pictures with a wallpaper selected in the preview pane](docs/screenshots/files.png)

File manager from Dux Labs

`dfiles` works as a standalone file manager. You can also use it for the open and save dialogs in other apps.

Open two folders in tabs or put them side by side. You get the same bookmarks and previews in the file picker.

## Install

See the [installation guide](https://duxlabs.dev/docs/dfiles/installation) for distro packages, or download `dfiles` from [Releases](https://github.com/duxlabs-dev/dux-files/releases). Install GVfs if you use network shares.

### Dependencies

To build from source, install Go 1.27.3 or newer, GNU Make (`gmake` on FreeBSD) and [dux-qt-runtime](https://github.com/duxlabs-dev/dux-qt-runtime). If you don't have the runtime installed, `make` builds it from the submodule. You'll need its [build dependencies](https://github.com/duxlabs-dev/dux-qt-runtime/blob/master/BUILD.md#dependencies).

```sh
git clone --recurse-submodules https://github.com/duxlabs-dev/dux-files.git
cd dux-files
make
sudo make install
```

Quick Look (Space) plays video and audio through the optional `QtMultimedia` QML module (`qt6-multimedia` on Arch) and highlights code through the optional `org.kde.syntaxhighlighting` module (`syntax-highlighting` on Arch). Without the first it shows an installation hint, without the second code shows as plain text. The nix package wires both in by default; `withMediaPreview = false` and `withSyntaxHighlighting = false` drop them.

## Usage

### CLI

```sh
dfiles ~/Downloads ~/Pictures
dfiles select "$PWD/README.md"
dfiles trash list
```

The first command opens one tab per folder. The second does what a browser's “Show in folder” button does.

## Desktop integration

To use Dux Files as your default file manager, run

```sh
xdg-mime default dev.duxlabs.files.desktop inode/directory
```

The file picker is a separate setting. `dfiles portal install` registers it, `dfiles portal status` shows the current setup and `dfiles portal uninstall` puts it back. See [desktop integration](https://duxlabs.dev/docs/dfiles/desktop-integration) for the portal and D-Bus details.

## Contributing

[Open an issue](https://github.com/duxlabs-dev/dux-files/issues) for questions about file operations or desktop integration. For PRs, include what you tested and whether it was on a local drive or a share. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE) · Copyright © 2026–2027 Dux Labs
