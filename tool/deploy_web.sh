#!/usr/bin/env bash
# Builds the website and deploys it to Firebase Hosting.
#
#   tool/deploy_web.sh            # website
#   tool/deploy_web.sh --rules    # also publish firestore.rules
set -euo pipefail
cd "$(dirname "$0")/.."

flutter build web --release

targets=hosting
[[ "${1:-}" == "--rules" ]] && targets=hosting,firestore:rules
firebase deploy --only "$targets"
