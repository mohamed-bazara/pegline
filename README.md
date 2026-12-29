# Pegline

A small native macOS app that hangs every screenshot, and the last thing you
copied, on a line at the top of your screen.

Pegline is a personal fork of [Tendedero](https://github.com/alejandrobujan/tendedero)
by [Alejandro Buján](https://alejandrobujan.com), based on version 2.3.0. It is
a separate project, not made or endorsed by him. If you are looking for the
original, get it at [tendedero.app](https://tendedero.app).

## Build

```sh
scripts/build-app.sh
open build/Pegline.app
```

Requires macOS 14 or later and the Swift toolchain. The build is signed with a
Developer ID or an Apple Development certificate from your keychain. Without
either it is signed ad hoc, and macOS may ask again for its permissions after a
rebuild.

Pegline has its own bundle id, settings and folders, so it can be installed
beside Tendedero. Run only one of them at a time: both change the floating
thumbnail of macOS while they run.

## Checks

```sh
swift scripts/check-strings.swift
scripts/test-reveal.sh
scripts/test-selection.sh
```

## Changes from the original

- New screenshots and copies hang quietly. Only the shortcut (Control, Option
  and T) or the menu bar icon shows the line, and it goes away with a click
  elsewhere or after five seconds without use.
- What you paste with Command and V, or drop anywhere, leaves the line. Its file
  stays. Control, Command and 1 to 9 paste one of the newest straight into the
  app in front.
- Screenshots stay until you paste them or take them down. Of what you copy only
  the last thing hangs, until you paste it once or copy something else. A copy
  you pin stays.
- Up to 100 things hang at once. They shrink to make room, then more lines
  appear below.
- A double click takes something down.
- Screenshots stay in the folder macOS saves them to. Pegline never changes it.
- Opened from Finder or Spotlight, it shows a settings window.

Noticing a paste and pasting for you need a permission, which the settings
window asks for. Everything else works without it. Up to macOS 27.2 it is called
Accessibility. Since 27.3 it is System & App Protection Override, and it has to
cover the entire Mac and all apps.

## Merging from upstream

```sh
git fetch upstream
git merge upstream/main
```

To keep merges small, the source folder, the Swift module and the translations
keep the name Tendedero. `L()` in `Localization.swift` and `scripts/build-app.sh`
swap it for Pegline in everything the app shows.

## License

MIT, see [LICENSE](LICENSE). The Tendedero name and icon belong to its author
and are not covered by it. Pegline uses its own name and its own icon, drawn by
`scripts/make-pegline-icon.swift`.
