# GitHub discoverability

Status: approved 2026-12-25, then narrowed by the owner to GitHub only (no website).

## Intent

Someone who has never heard of Clipwise should be able to find it by searching for what
it does, understand it within seconds of opening the page, and trust it enough to
download it.

The name alone is not enough: many unrelated repositories, mostly video tools, are also
called Clipwise. The pages must therefore always pair the name with "clipboard manager"
and "macOS" or "Mac".

## Approaches

- **GitHub page only (chosen).** README, screenshots, description and topics. One place
  to maintain.
- **GitHub page and a GitHub Pages website.** More pages to rank with, but a second place
  to keep current. Approved first, then dropped by the owner.
- **Homebrew.** The official cask repository requires apps that pass Gatekeeper, and
  Clipwise is not notarized. Out of scope.

## What changes

- `README.md`: what it is, download link, screenshots, features, privacy, installation,
  shortcuts, FAQ, building from source.
- `README.vi.md`: the same page in Vietnamese. The two link to each other.
- `docs/images/`: screenshots of the real app, and a social preview image.
- Repository description and topics, changed on GitHub after the owner has seen them.

## Rules

- Every claim must match the shipped 1.1.0 code. Say plainly that the app is not
  notarized, and what the image-text and password detection do not catch.
- No invented reviews, user counts or rankings, and no claims about other apps.
- Screenshots use sample data from an in-memory store, never the owner's history.
- Search phrases appear where they describe the app; no keyword lists.
- Link to the latest release page rather than a versioned file, so a release does not
  leave the README pointing at an old download.

## Non-goals

A website, notarization, Homebrew, and changes to the app itself.
