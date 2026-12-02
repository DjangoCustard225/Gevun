#!/usr/bin/env bash
# Runs the UI screenshot tour on a fresh iPad simulator (upright and sideways) and a fresh iPhone
# simulator (upright), then copies the screenshots out of the test results as PNG files.
#
# Usage: GEVUN_SERVER=https://demo.navidrome.org GEVUN_USERNAME=demo GEVUN_PASSWORD=demo \
#        Scripts/TakeScreenshots.sh [work directory] [output directory]
set -euo pipefail

repo_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_directory"
work_directory="${1:-build/screenshots}"
output_directory="${2:-dist/screenshots}"
: "${GEVUN_SERVER:?Set GEVUN_SERVER to the Navidrome server to sign in to.}"
mkdir -p "$work_directory" "$output_directory"
work_directory="$(cd "$work_directory" && pwd)"
output_directory="$(cd "$output_directory" && pwd)"

swift Scripts/GenerateXcodeProject.swift

# A simulator to create: the device type of an available simulator whose name contains the first
# preferred model found, on the newest iOS runtime that has one. Some runtimes only support a single
# new device, so the runtime is chosen together with the device. Prints "<device type> <runtime>".
simulator() {
    xcrun simctl list runtimes --json > "$work_directory/runtimes.json"
    xcrun simctl list devices available --json | python3 -c '
import json, sys
runtimes = json.load(open(sys.argv[1]))["runtimes"]
newest_first = sorted(
    (r for r in runtimes if r["isAvailable"] and r["platform"] == "iOS"),
    key=lambda r: [int(p) for p in r["version"].split(".")], reverse=True)
devices = json.load(sys.stdin)["devices"]
for preference in sys.argv[2:]:
    for runtime in newest_first:
        matches = [d["deviceTypeIdentifier"] for d in devices.get(runtime["identifier"], [])
                   if preference in d["name"]]
        if matches:
            print(sorted(matches)[-1], runtime["identifier"])
            sys.exit()
sys.exit("No available simulator matches " + ", ".join(sys.argv[2:]))' "$work_directory/runtimes.json" "$@"
}

created=()
cleanup() {
    # The expansion guard keeps an empty list from tripping `set -u` in older Bash.
    for udid in ${created[@]+"${created[@]}"}; do xcrun simctl delete "$udid" >/dev/null 2>&1 || true; done
}
trap cleanup EXIT

# Builds once, then runs the tests on each simulator from the same build.
xcodebuild build-for-testing -project Gevun.xcodeproj -scheme Gevun -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work_directory/DerivedData" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= | tail -n 20

status=0
run_tour() {
    local name="$1" type runtime
    read -r type runtime <<< "$2"
    shift 2
    local udid
    udid="$(xcrun simctl create "Gevun $name" "$type" "$runtime")"
    created+=("$udid")
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" -b >/dev/null
    xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 \
        --wifiBars 3 || true
    echo "Taking $name screenshots on $type ($runtime)"
    TEST_RUNNER_GEVUN_SERVER="$GEVUN_SERVER" \
        TEST_RUNNER_GEVUN_USERNAME="${GEVUN_USERNAME:-demo}" \
        TEST_RUNNER_GEVUN_PASSWORD="${GEVUN_PASSWORD:-demo}" \
        xcodebuild test-without-building -project Gevun.xcodeproj -scheme Gevun \
        -destination "id=$udid" -derivedDataPath "$work_directory/DerivedData" \
        -resultBundlePath "$work_directory/$name.xcresult" "$@" | tail -n 40 || status=1
    mkdir -p "$work_directory/$name-attachments"
    xcrun xcresulttool export attachments --path "$work_directory/$name.xcresult" \
        --output-path "$work_directory/$name-attachments"
    xcrun simctl shutdown "$udid" || true
}

ipad="$(simulator 'iPad Pro 13' 'iPad Pro' 'iPad Air' 'iPad')"
iphone="$(simulator 'Pro Max' 'iPhone')"
run_tour iPad "$ipad"
run_tour iPhone "$iphone" -only-testing:GevunUITests/ScreenshotTour

# Attachments are exported under generated names; the manifest maps them back to the names the
# tour gave them, such as iPad-landscape-03-album.
python3 - "$work_directory" "$output_directory" <<'PYTHON'
import json, pathlib, re, shutil, subprocess, sys
work, output = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
count = 0
for manifest in work.glob("*-attachments/manifest.json"):
    for test in json.loads(manifest.read_text()):
        for attachment in test.get("attachments", []):
            suffix = pathlib.Path(attachment["exportedFileName"]).suffix
            # Xcode also attaches text notes, such as element descriptions after a wait; only
            # screenshots are kept.
            if suffix.lower() not in (".png", ".jpg", ".jpeg", ".heic"):
                continue
            name = attachment.get("suggestedHumanReadableName", attachment["exportedFileName"])
            name = re.sub(r"_\d+_[0-9A-Fa-f-]{36}(?=\.\w+$)", "", name)
            # Artifact uploads refuse characters some file systems can't hold.
            name = re.sub(r'[\\/"*:<>?|\r\n]', "-", name)
            if not name.endswith(suffix):
                name += suffix
            if attachment.get("isAssociatedWithFailure") or name.startswith("timed-out"):
                name = test.get("testIdentifier", "test").replace("/", "-") + "-" + name
            shutil.copy(manifest.parent / attachment["exportedFileName"], output / name)
            # Screenshots are saved in the device's upright shape, so sideways ones are turned the
            # right way up (the tour holds the device with its home edge on the right).
            if "-landscape-" in name:
                subprocess.run(["sips", "--rotate", "270", str(output / name)], check=True, capture_output=True)
            count += 1
print(f"Saved {count} screenshots to {output}")
if count == 0:
    sys.exit("No screenshots were taken.")
PYTHON

if [[ $status -ne 0 ]]; then
    echo "Some screens couldn't be captured. Check the test results for the ones that timed out." >&2
fi
