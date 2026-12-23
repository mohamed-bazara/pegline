# Pegline

A small native macOS app that hangs every screenshot, and anything you copy,
on a line at the top of your screen.

Pegline is a personal fork of [Tendedero](https://github.com/alejandrobujan/tendedero)
by [Alejandro Buján](https://alejandrobujan.com), based on version 2.3.0. It is
a separate project, not made or endorsed by him. If you are looking for the
original, get it at [tendedero.app](https://tendedero.app).

## Build

```sh
scripts/build-app.sh
open build/Pegline.app
```

Requires macOS 14 or later and the Swift toolchain. Builds without a Developer
ID are signed ad hoc, so macOS may ask again for folder access after a rebuild.

Pegline has its own bundle id, settings and folders, so it can be installed
beside Tendedero. Let only one of them handle your screenshots: both change the
same macOS screenshot settings.

## Checks

```sh
swift scripts/check-strings.swift
scripts/test-inbox.sh
scripts/test-reveal.sh
scripts/test-selection.sh
```

## Changes from the original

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
