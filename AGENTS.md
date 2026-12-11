# AGENTS.md — TeteFSD Cross-Device Maintenance Guide

See [.agents/rules/project-context.md](.agents/rules/project-context.md) for the complete architecture, privacy isolation policy, iOS 16.0 build rules, and GitHub Actions IPA workflow.
*(Local-only deployment notes live in gitignored `.agents/rules/project-context.local.md` and `ios/App/Resources/LocalDefaults.plist`.)*

## Quick Commands

```bash
# 1. Run all pure-Swift unit tests (Grafana decoder, GCJ-02, FSD analytics, MP4 SEI & multi-cam layouts)
cd ios && swift test

# 2. Run server FSD & OAuth unit tests
cd server && python3 -m unittest discover -s tests

# 3. Build Release IPA locally & archive versioned IPA to iCloud Drive (TeteFSD/)
./ios/scripts/release_ipa.sh

# 4. Sync sanitized source code to GitHub (as mymolasses) + local backups
./scripts/sync_cloud.sh "describe your changes"
```
