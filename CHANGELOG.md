# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-07-09

### Added
- Created a robust `test/` suite validating parsing and utility functions.
- Integrated automated GitHub Action workflow building and testing capabilities.
- Added comprehensive documentation templates for issues and pull requests.

### Changed
- Reorganized codebase into clean modular architecture (`core/`, `features/`, `services/`).
- Moved helper constants, themes, widgets, and utility files into subdirectories under `lib/core/`.
- Fixed compiler lints and analyzer warnings:
  - Addressed builder underscores, unused variables, and imports.
  - Removed undefined imports and private dead fields.

### Removed
- Cleaned up obsolete build tools (`builder.exe` & `builder.json`), backups (`lib.zip`), and temporary/duplicate analysis files.
- Removed unused local directories (`ios-builder/`).
