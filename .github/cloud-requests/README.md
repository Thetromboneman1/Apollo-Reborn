# Cloud requests

Changing a file here on any branch except `main` starts a workflow for that
branch. This is how Claude cloud sessions, which can push but can't press
"Run workflow", ask for work. See `docs/cloud-phone-build.md`.

| File | Starts |
|---|---|
| `phone-build.json` | Phone build: build, sign, publish to the install page |
| `upstream-sync.json` | Boneman Upstream Sync: upstream main + every open upstream PR |

Content: `{"requested_at": "<UTC time>", "note": "<shown on the install page>"}`.
