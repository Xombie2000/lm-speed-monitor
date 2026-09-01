# Changelog

All notable changes to LM Speed Monitor are documented here.

## [0.1.0] - 2026-08-31

### Added

- Native SwiftUI monitor, menu-bar display, and floating window
- Real LM Studio generation statistics from `lms log stream`
- Recent-history chart and rolling 10-generation average
- Model-name discovery using generation metadata and `lms ps --json`
- ChatGPT-ready Markdown comparison report
- Clear-history controls with confirmation
- Persistent local history and automatic reconnect
- Dependency-free core test suite and GitHub Actions CI

### Fixed

- Nested `model_display_name` values are resolved correctly when contained inside a `model` object
- Monitoring child processes are terminated when the app quits
- Statistics from pre-release bundle identifiers migrate automatically on upgrade
