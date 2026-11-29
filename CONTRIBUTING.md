# Contributing to Fasel Plus

First off, thank you for considering contributing to Fasel Plus! It is people like you who make this tool great.

Following these guidelines helps preserve the quality of the codebase and makes reviewing your contributions faster.

---

## 🛠 Development Workflow

1. **Fork the Repository:** Create your own fork of the project.
2. **Create a Branch:** Create a branch for your feature or bug fix:
   ```bash
   git checkout -b feature/your-feature-name
   ```
3. **Write Code:** Implement your changes.
4. **Follow Code Standards:**
   - Adhere to the [Effective Dart](https://dart.dev/effective-dart) style guide.
   - Run formatting (`dart format .`) and static analysis (`flutter analyze`).
   - Write unit tests under the `test/` directory for any new parsing, scraping, or state management code.
5. **Run Tests:** Ensure all tests pass:
   ```bash
   flutter test
   ```
6. **Commit Changes:** Keep commits small, logical, and descriptive.
7. **Submit a Pull Request:** Describe the changes clearly in your PR description.

---

## 🐛 Reporting Bugs

Before reporting a bug, please search the issue tracker to see if the problem has already been reported.

When opening a new issue, please include:
- A clear description of the bug.
- Steps to reproduce the bug.
- Expected vs. actual behavior.
- Device/platform details (e.g. Android TV, iOS simulator).
- Relevant log files or screenshots.

---

## 💡 Suggesting Enhancements

We welcome suggestions for new features! To propose an enhancement:
- Open an issue describing the feature.
- Explain the use case and why it would be beneficial.
- Provide mockups or design concepts if applicable.
