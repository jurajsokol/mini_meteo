---
name: meteo-public-repo
description: Keep sensitive data out of Mini Meteo when creating, editing, generating, reviewing, staging or publishing repository files and release artifacts. Applies to Rust, PlatformIO, Flutter, Supabase, tooling, documentation and tests.
---

# Mini Meteo public repository

Treat every file intended for Git or distribution as public. Apply these checks to the current task. A full history audit is separate work.

## Keep private inputs separate

- Use the existing ignored `local/cloud.json` for the deployment URL and Flutter publishable key, and `local/ports.ini` for machine-specific port settings. Use placeholders in shared templates, including `.env.example`. Keep Supabase service-role keys, signing keys and other privileged credentials in backend or CI secret storage.
- Keep Wi-Fi details, station tokens and pairing codes on the device. Keep user sessions in app secure storage. Never embed real credentials in source, build defaults, test fixtures or command examples. Avoid printing them in errors, debug output or serial logs.
- Use synthetic settings records, coordinates, readings and account data for tests and previews. Replace private host paths, SSIDs, network addresses, MACs, USB serial numbers, device IDs, project references and personal location labels with portable or fictional values. Preserve public hardware details, pin assignments, API field names, public trust roots and license notices.
- Keep flash and NVS backups, crash dumps, raw logs, configured firmware, APKs and private exports outside the checkout. For shared screenshots, diagrams and generated files, check the rendered content, embedded metadata, QR codes and source inputs. Regenerate from sanitized inputs. The public font and icon bitmaps under `firmware/meteo-core/assets/` are intentional.

## Check the change

1. Run `git status --short -uall`, `git diff --name-only` and `git diff --cached --name-only`. Review the affected additions, including untracked files and any previously staged versions that would be committed. Check binary files separately. Avoid dumping sensitive contents to the terminal or chat.
2. Before storing private local settings, verify the path with `git check-ignore -v -- <path>` and confirm `git ls-files -- <path>` returns nothing. Ignore rules do not protect tracked files. Prefer an existing private location. Never force-add ignored secrets.
3. Before a requested commit or release, check the exact staged changes or release contents. Use a local secret scanner with redacted output when available. Never upload private material to a scanner. Stage only reviewed paths when staging is authorized.
4. Remove sensitive data introduced by your own changes and recheck. For suspected existing exposure, report only the path, field or data category and affected scope. Withhold affected files from publication and continue safe work. Recommend rotation for exposed credentials. Preserve unrelated work and obtain explicit authorization before changing credentials, deleting user data or rewriting Git history.
