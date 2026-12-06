# Thermal Guard

Claude builds, tests and publishes this app. docs/development.md describes how the app works.

- Build: `./build.sh`. Build and install to ~/Applications: `./build.sh --install`.
- Test: `swift test`.
- Publish a version: change `VERSION`, commit, push, then `scripts/release.sh`. Do this only when the user asks. Before the first release on a Mac, check the setup in docs/development.md, "Setup on a new Mac".
- The Intel MacBook Pro that this was written on crashes under long heavy load. Do not start long heavy CPU jobs on it.
- A release has code for Intel and Apple silicon. The SMC keys for Apple silicon were checked only on an M2 Pro. The keys for the M1 and the M3 are from the Stats app and were not checked. See "Apple silicon" in docs/development.md.
