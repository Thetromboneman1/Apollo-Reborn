#!/bin/sh
set -eu

repo=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)

python3 - "$repo" <<'PY'
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])

# These files used to make operational requests or route sign-in to Old Reddit.
# Inbound URL compatibility lives elsewhere and is intentionally not scanned.
runtime_files = [
    "src/ApolloWebJSON.m",
    "src/ApolloUserFlair.xm",
    "src/ApolloBadgeBookScraper.m",
    "src/ApolloWebAuthViewController.m",
    "src/ApolloWebSessionLoginViewController.m",
    "userscript/apollo-oauth-helper.user.js",
]
# Comments and log messages may name the host. Strings are matched first so
# "https://" isn't taken for a comment.
token = re.compile(r'"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*.*?\*/', re.S)
def without_comments(text):
    text = token.sub(lambda m: m.group(0) if m.group(0).startswith('"') else " ", text)
    return re.sub(r'ApolloLog\(@"(?:\\.|[^"\\\n])*"', "ApolloLog(", text)

# ApolloWebJSON.m also reads the answers of the route table's last-resort route,
# so it may compare a host with Old Reddit's. It may not build a request to it.
recognizer = 'isequaltostring:@"old.reddit.com"'
# Sign-in names the host once, for the fallback checked below.
sign_in_host = 'kapollowebautholdreddithost = @"old.reddit.com"'
for relative in runtime_files:
    text = without_comments((root / relative).read_text()).lower()
    if relative == "src/ApolloWebJSON.m":
        text = text.replace(recognizer, "")
    if relative == "src/ApolloWebAuthViewController.m":
        text = text.replace(sign_in_host, "", 1)
    if "old.reddit.com" in text:
        raise SystemExit(f"operational Old Reddit dependency remains in {relative}")

# Sign-in may use Old Reddit by itself only where Reddit's own consent page can't
# render (iOS 15 and earlier), and has to carry on without it when refused.
sign_in = without_comments((root / "src/ApolloWebAuthViewController.m").read_text())
def method(signature):
    return sign_in.split(signature + " {", 1)[1].split("\n}", 1)[0]
if not re.search(r"@available\(iOS 16(\.0)?, \*\)\)\s*\{?\s*return YES;", method("- (BOOL)_isModernRedditSupported")):
    raise SystemExit("iOS 16 and later must count as able to use Reddit's own sign-in page")
automatic = method("- (BOOL)_usesOldRedditAutomatically")
if "![self _isModernRedditSupported]" not in automatic:
    raise SystemExit("sign-in uses Old Reddit by itself on iOS 16 or later")
if "!self.oldRedditUnavailable" not in automatic:
    raise SystemExit("sign-in keeps using Old Reddit after it was refused")

# Old Reddit may only back up another route, never be an endpoint's first one.
routes = without_comments((root / "src/ApolloWebJSONRoutes.m").read_text())
table = routes.split("ApolloWebJSONRouteBuiltInTable(void) {", 1)[1].split("\n}", 1)[0]
if "@(ApolloWebJSONRouteOAuth)" not in table:
    raise SystemExit("the built-in route table moved; update this check")
if re.search(r"@\[\s*@\(ApolloWebJSONRouteOld", table):
    raise SystemExit("an endpoint goes to Old Reddit first")

flair = (root / "src/ApolloUserFlair.xm").read_text()
if "ApolloUserFlairWebOptionsFromHTML" in flair or 'ApolloUserFlairWebRequest(@"/api/flairselector"' in flair:
    raise SystemExit("keyless flair choices still parse the legacy HTML selector")
if "api/user_flair_v2?raw_json=1" not in flair:
    raise SystemExit("keyless flair choices are not using the modern JSON endpoint")

state = (root / "src/ApolloState.h").read_text()
settings = (root / "src/settings/CustomAPIViewController.m").read_text()
startup = (root / "src/Tweak.xm").read_text()
if "ShareLinkHostRetiredOldReddit = 1" not in state:
    raise SystemExit("retired share-host value must remain reserved for backup compatibility")
if "ShareLinkHostOldReddit" in state + settings:
    raise SystemExit("Old Reddit is still selectable as an outbound share host")
if "sShareLinkHost == ShareLinkHostRetiredOldReddit" not in startup:
    raise SystemExit("stored Old Reddit share-host values are not migrated")

readme = (root / "README.md").read_text().lower()
if "old.reddit.com/prefs" in readme:
    raise SystemExit("README still requires the legacy preferences page")

# Keep inbound compatibility. Existing old links must still open in Apollo even
# though Apollo no longer generates or depends on that host.
link_tests = (root / "safari-extension/link-utils.test.js").read_text().lower()
if "old.reddit.com" not in link_tests:
    raise SystemExit("inbound Old Reddit URL compatibility lost its regression fixture")

# The announcement is context only: Apollo has no RSS feature to migrate.
source_roots = [root / "src", root / "widgets"]
for source_root in source_roots:
    for path in source_root.rglob("*"):
        if not path.is_file() or path.suffix.lower() not in {".m", ".mm", ".h", ".xm", ".swift", ".js"}:
            continue
        text = path.read_text(errors="ignore").lower()
        if ".rss" in text or "application/rss" in text or "application/atom+xml" in text:
            raise SystemExit(f"unexpected RSS dependency in {path.relative_to(root)}")

print("Old Reddit dependency policy checks passed")
PY
