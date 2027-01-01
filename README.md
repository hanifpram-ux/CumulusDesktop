<p align="center">
  <img src="macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_256.png" width="120" alt="Cumulus icon">
</p>

<h1 align="center">Cumulus Desktop</h1>

<p align="center">
  <b>Your cloud buckets and servers, as easy to use as a folder on your computer.</b><br>
  An alternative to FileZilla Pro and similar paid apps for S3-compatible storage, SFTP, FTP and WebDAV.
</p>

<p align="center">
  <a href="https://github.com/hanifpram-ux/CumulusDesktop/releases/latest/download/Cumulus-windows-x64.zip"><img src="docs/download-windows.png" width="250" alt="Download for Windows"></a>
  <a href="https://github.com/hanifpram-ux/CumulusDesktop/releases/latest/download/Cumulus-macos.zip"><img src="docs/download-macos.png" width="250" alt="Download for macOS"></a>
  <a href="https://github.com/hanifpram-ux/CumulusDesktop/releases/latest/download/Cumulus-linux-x64.deb"><img src="docs/download-linux.png" width="250" alt="Download for Linux"></a><br>
  <sub>Free. Linux: the button is a <code>.deb</code> for Ubuntu and Debian, or get the <a href="https://github.com/hanifpram-ux/CumulusDesktop/releases/latest/download/Cumulus-linux-x64.tar.gz">portable .tar.gz</a>. <a href="#getting-started">How to install</a> · <a href="https://github.com/hanifpram-ux/CumulusDesktop/releases">All releases</a></sub>
</p>

Cumulus is a desktop file manager for Windows, macOS and Linux, built with Flutter. Connect a bucket or server, drag your files in,
and manage everything with tabs, keyboard shortcuts and a command palette.

> **Bahasa Indonesia:** Cumulus adalah file manager desktop (Windows, macOS, dan Linux) untuk Cloudflare R2, Amazon S3, Backblaze B2, Google
> Cloud Storage, SFTP, FTP/FTPS, WebDAV, dan lainnya. Cocok sebagai alternatif jika Anda mencari pengganti FileZilla Pro atau
> aplikasi berbayar sejenis untuk mengelola cloud storage dan hosting.

## Why Cumulus?

- **One app for many providers.** SFTP, FTP and FTPS servers, Cloudflare R2, Amazon S3, Backblaze B2, Google Cloud Storage, Wasabi,
  DigitalOcean Spaces, MinIO, any other S3-compatible service, and WebDAV.
- **Checks who it is talking to.** The first time you connect to an SFTP server, or to an FTPS server whose
  certificate your system does not trust, Cumulus shows its fingerprint and asks. It warns you if it ever changes.
- **Built for big batches.** Run up to 50 uploads and 50 downloads in parallel. Large S3 uploads are split into parts.
- **Handles bad connections.** Stalled transfers are detected, temporary failures are retried, and interrupted
  downloads resume where they stopped when the server supports it.
- **Batch rename.** Find and replace (with regex), numbering, case changes, dates, extensions and more.
- **Encrypted credentials.** Saved servers are encrypted with AES-256-GCM, and the master key is kept in the
  operating system's secure storage.
- **Works with AI assistants.** A built-in, local-only MCP server lets clients such as Claude Code manage your files.
  Delete and overwrite are off by default.

## Is it the right alternative for you?

| You need | Cumulus |
|---|---|
| S3-compatible storage (R2, S3, B2, GCS, Wasabi, Spaces, MinIO) | Yes |
| SFTP, with a password or a private key | Yes |
| FTP and FTPS (explicit or implicit) | Yes, see [FTPS limits](#ftps-limits) |
| WebDAV | Yes |
| Tabs, drag and drop, command palette, batch rename | Yes |
| Image and text preview | Yes |
| AI assistant access through MCP | Yes |
| Google Drive, Dropbox or OneDrive | No |

Cumulus is an independent project and is not affiliated with FileZilla or any of the storage providers listed here.

## Getting started

**Windows (64-bit):** download `Cumulus-windows-x64.zip` from the
[latest release](https://github.com/hanifpram-ux/CumulusDesktop/releases/latest), extract it, and run
`cumulus_desktop.exe` in the `Cumulus` folder. No installation needed. The app is not code-signed yet, so Windows
SmartScreen may show a warning the first time.

**macOS (10.15 or newer, Apple Silicon and Intel):** download `Cumulus-macos.zip` from the
[latest release](https://github.com/hanifpram-ux/CumulusDesktop/releases/latest), extract it, and move `Cumulus.app`
to Applications. The app is not notarized by Apple yet, so macOS blocks it the first time. Open it once, then go to
**System Settings > Privacy & Security** and choose **Open Anyway**.

**Ubuntu 22.04+ and Debian 12+ (64-bit):** download `Cumulus-linux-x64.deb` and install it. Cumulus then appears in
your applications menu.

```
sudo apt install ./Cumulus-linux-x64.deb
```

**Other Linux distributions (64-bit):** extract `Cumulus-linux-x64.tar.gz` and run `cumulus_desktop`. It needs GTK 3,
libsecret, `zenity` or `kdialog` for file dialogs, and a password store such as GNOME Keyring or KWallet.

**Building it yourself:** use the [Flutter SDK](https://docs.flutter.dev/get-started/install)
(Dart 3.12.2 or newer) and your platform's desktop toolchain:

```
flutter pub get
flutter build windows --release   # on Windows
flutter build macos --release     # on macOS
flutter build linux --release     # on Linux
```

Open the app, choose your provider, enter your access keys and bucket (or the address and login of your server),
and connect. **Test Connection** checks the details before you save them.

### FTPS limits

If your server offers SFTP, prefer it. Some FTPS servers will not work with Cumulus yet:

- Servers that require the data connection to reuse the TLS session. This is the default in FileZilla Server and in
  some vsftpd and ProFTPD setups.
- Servers that insist on a TLS "close notify" message at the end of an upload.

Plain FTP sends your password and files unencrypted. Cumulus only uses it if you choose it.

## Uploading

- **Drag & drop** files and/or folders from Explorer anywhere onto the window to upload into the open folder.
  Drop onto a folder row/card or a breadcrumb segment to upload straight into that folder.
- Dropping again while an upload is running adds the files to the same queue.
- Or use **Upload files** (Ctrl+U) / **Upload folder** (Ctrl+Shift+U).

## Working with files

Click selects, Ctrl+click / Shift+click extends the selection, double-click opens (folders) or previews (files).
With something selected, the toolbar turns into an action bar (Open, Download, Rename, Copy, Move, Copy link,
Delete). Right-click anything for a context menu.
Folders can be opened in **tabs**: middle-click a folder (opens in the background), right-click → "Open in new tab",
or Ctrl+Enter. Files can be dropped onto a tab to upload into that tab's folder. **Ctrl+K** opens the command palette with every action.

| Shortcut | Action | Shortcut | Action |
|---|---|---|---|
| Ctrl+K | Command palette | F2 | Rename |
| Ctrl+U / Ctrl+Shift+U | Upload files / folder | Del | Delete |
| Ctrl+Shift+N | New folder | Ctrl+C / Ctrl+X / Ctrl+V | Copy / cut / paste |
| Ctrl+D | Download selection | Ctrl+L | Copy link(s) |
| Ctrl+A / Esc | Select all / clear | Enter | Open |
| ↑ / ↓ (Shift) | Move (extend) selection | Backspace, Alt+↑ | Up one level |
| F5 / Ctrl+R | Refresh | Ctrl+F | Filter this folder |
| Ctrl+1 / Ctrl+2 | List / grid view | Ctrl+H | Download history |
| Ctrl+T | New tab | Ctrl+W | Close tab |
| Ctrl+Tab / Ctrl+Shift+Tab | Next / previous tab | Ctrl+Enter | Open selected folder in new tab |

## MCP server (AI assistants)

Cumulus includes a [Model Context Protocol](https://modelcontextprotocol.io) server so AI clients can browse,
search, upload, download, rename, copy/move and (optionally) delete files on the connected server.

1. Click the **MCP** chip in the header and turn on **Enable MCP server**.
2. Copy the setup snippet for your client from the same dialog, e.g. for Claude Code:

   ```
   claude mcp add --transport http cumulus http://127.0.0.1:8765/mcp --header "Authorization: Bearer <token>"
   ```

- Streamable HTTP transport, bound to `127.0.0.1` only, bearer-token protected.
- Delete and overwrite are **off by default**; enable "Allow delete & overwrite" in the dialog to permit them.
- Tools act on whichever server is connected in the window, and everything shows up in the transfer panel and
  activity log. Cumulus must be running.

Tools: `get_status`, `list_servers`, `switch_server`, `list_files`, `search_files`, `open_folder`,
`create_folder`, `rename`, `move`, `copy`, `delete`, `upload`, `download`, `transfer_status`, `get_public_url`,
`read_text_file`, `write_text_file`.

## Development

```
flutter pub get
flutter test
flutter run -d windows
```

## License

Cumulus is licensed under the [GNU General Public License v3.0](LICENSE).
