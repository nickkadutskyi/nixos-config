# Rex

Imported by `../darwin.nix`. Home Manager installs `rex/init.lua` and
`rex/themes/{jb-light,jb-dark}` under its XDG config directory and sets the
supported macOS appearance preferences. Ghostty remains configured separately.
Rex accepts Ghostty theme files, so both apps share `../ghostty/themes` rather
than maintaining duplicate palettes.

## Apply

Install Rex separately. Quit the app before your usual Darwin rebuild so
it reads the new preferences on launch. After reopening, run in a Rex terminal:

```sh
rex config check
rex config reload
```

Then run **Import JB Light and Dark Themes** from the command palette.
`rex do import_jb_themes` works only while Remote Control is on in Settings >
General > Client Info. It's off here, since it lets every server the app is
connected to act in the app.

The action imports and selects both themes through Rex's own importer.
Run it once per Mac and again after changing theme colors; Rex copies imports
into its preferences rather than watching the source files. Existing custom
themes are not replaced by Home Manager. Rex may create another imported theme
when this action is repeated. Appearance follows the system.

`Cmd+Shift+J` writes the current terminal screen and scrollback to a temporary
text file and pastes its shell-quoted path. `Cmd+Option+Shift+J` opens that file
with the default macOS app. These actions require a local macOS Rex server;
files remain in its temporary directory for subsequent use.

## Signing and GitHub from Rex on iPhone

Home Manager installs [Silo](https://github.com/leros1337/silo) on the two
Macs and the Linux Air. Its user service stays idle until the first setup.
Do this once per machine from a terminal you can scan with the phone.

1. Create two Secure Enclave P-256 keys in Silo named `github` and `signing`.
   Use the same phone keys on all three machines.
2. Run `rex-silo-setup`. It initializes Silo with its default public relay,
   starts the managed service and displays a pairing QR code. Scan it in
   Silo, compare the codes on both screens, then confirm in the terminal.
   Skip Silo's own service and SSH config installers. Home Manager owns both.
3. Register `~/.ssh/silo/github.pub` on GitHub as an authentication key and
   `~/.ssh/silo/signing.pub` as a signing key. This only needs doing once.
   For local verification, check the signing fingerprint against the phone,
   then add the public key as a second line for the same email in
   [allowed_signers](../git/allowed_signers) and rebuild. Keep the desktop key.
4. Run `rex-ssh-agent-select` in the pane. Expect `mobile` when the owner is
   a connected iOS app. Check `ssh -G github.com | grep ^identityagent` for
   the Silo socket. Try `git ls-remote origin HEAD` in a GitHub SSH checkout.

The selector checks the current block at the start of a request. Unowned
panes, failed lookups, desktop clients, plain SSH and `NO1P` keep the usual
desktop route. For a background process with a stale `REX_BLOCK`, override
one command with `REX_SSH_MODE=mobile git fetch` or `REX_SSH_MODE=desktop jj
commit`. The override selects a route and still requires the agent's approval.

Mobile mode routes the usual Git and jj signing key and direct SSH connections
to `github.com` or `ssh.github.com`. Other signing keys and deploy aliases
keep their existing configuration. The session's Mac forward remains in
place. If the phone is unavailable, check `silo-agent status` and use
`rex-silo-setup --keys-only` to refresh public files after renaming keys.

## Conversion limits

The public Lua API does not configure typography or persistent client themes.
The `Workspace.*` preferences in `default.nix` were checked against installed Rex
0.1.0 (2083); they are private, version-dependent settings, not a documented
Lua API. `rex config check` validates Lua only, not those preferences. Only
values that differ from Rex's built-in defaults are set; the defaults were read
from a copy of build 1940 running with empty preferences. Keys added since then
whose defaults could not be confirmed are grouped and marked in `default.nix`.

- Pane behavior and appearance preserve the saved UI choices: glass panes
  without program-background tinting, and an always-visible active-pane border
  at approximately 40% opacity.
- Horizontal and vertical terminal padding are both 7; padding color keeps
  Rex's default, Extend.
- TX-02 Retina, 14 pt, Symbols Nerd Font fallback, +30% cell height, disabled
  ligatures, a bar cursor (applications may override it), and left Option as Alt
  are mapped to the corresponding Rex preferences.
- Rex's ligature toggle approximates `font-feature = -calt`. No verified setting
  was found for `+ss01`, a separate bold face, disabling synthetic styles,
  underline offsets/thickness, or cursor thickness.
- No exact mapping was found for `minimum-contrast = 1.1`, padding balancing,
  Ghostty's bell features, mouse hiding, padded-notch fullscreen, titlebar style,
  or the shell-integration feature list. Rex retains its own behavior for these.
- No equivalent global quick-terminal action was found; `Cmd+Ctrl+T` and the
  bottom-position/zero-animation settings are not mapped to a different action.
- Ghostty's update channel and auto-download settings are not applied to Rex.

References: [configuration](https://www.superlogical.com/rex/docs/customize/config),
[Lua API](https://www.superlogical.com/rex/docs/reference/lua).
