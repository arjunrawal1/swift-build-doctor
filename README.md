# swift-build-doctor

Finds what makes a Swift or Xcode build slow.

`swift-build-doctor` reads a repository's project files, package manifests and build settings, and reports a short, ranked list of build-time problems. Each finding gives an estimated cost for cold builds and for incremental builds, and a concrete fix. It needs no build to run. Given a build log, it reports measured costs in place of estimates. Output is a terminal report or JSON.

## Status

Pre-release. The design is still being written, and there is nothing to install or run yet.

## License

MIT. See [LICENSE](LICENSE).
