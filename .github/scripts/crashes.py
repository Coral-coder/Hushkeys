#!/usr/bin/env python3
"""Downloads TestFlight crash reports (the ones sent from the TestFlight crash prompt) for Hushkeys
into ./crashes, newest first. Uses the same App Store Connect key as the upload."""
import os
import sys
import urllib.parse

sys.path.insert(0, os.path.dirname(__file__))
from asc import call, find_app, make_token  # noqa: E402

token = make_token()
app = find_app(os.environ.get("BUNDLE_ID", "com.lightwave.hush"), token)
if not app:
    sys.exit("app not found")
os.makedirs("crashes", exist_ok=True)
subs = call("GET", "/apps/{}/betaFeedbackCrashSubmissions?limit=20&sort=-createdDate".format(app["id"]), token)
print("crash submissions:", len(subs.get("data", [])))
for sub in subs.get("data", []):
    a = sub["attributes"]
    print(sub["id"], a.get("createdDate"), a.get("buildBundleId"), a.get("appPlatform"), a.get("osVersion"),
          a.get("deviceModel"), repr((a.get("comment") or "")[:120]))
    try:
        log = call("GET", "/betaFeedbackCrashSubmissions/{}/crashLog".format(urllib.parse.quote(sub["id"])), token)
        text = log.get("data", {}).get("attributes", {}).get("logText") or ""
    except SystemExit as error:
        text = "could not fetch: {}".format(error)
    with open("crashes/{}.txt".format(sub["id"]), "w") as f:
        f.write(text)
