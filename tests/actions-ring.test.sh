#!/usr/bin/env bash
#
# Contract tests for the Logi Actions Ring: the spec chezmoi renders from
# .chezmoidata/actions-ring.yaml and the work profile, and
# dotfiles-actions-ring-sync writing it into a fixture Logi Plugin Service
# folder. Logi itself is never paused or touched.
#
# Run with: bash tests/actions-ring.test.sh

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd -P)"
# shellcheck source=tests/lib/contract-test.sh
source "${SCRIPT_DIR}/lib/contract-test.sh"

SPEC_TEMPLATE="${SOURCE_DIR}/private_dot_local/private_share/dotfiles/actions-ring/private_spec.json.tmpl"
SYNC="${SOURCE_DIR}/private_dot_local/private_bin/executable_dotfiles-actions-ring-sync"
ICONS="${SOURCE_DIR}/private_dot_local/private_share/dotfiles/actions-ring/icons"
HOOK="${SCRIPTS_DIR}/run_onchange_after_45-darwin-actions-ring.sh.tmpl"
LOGI="${TMP_ROOT}/logi"
RINGS="${LOGI}/Applications/Loupedeck72"
BACKUPS="${TMP_ROOT}/backups"
FAKE_HOME="${TMP_ROOT}/home"
RSVG_STUB="${TMP_ROOT}/rsvg-convert"
SEP='#¤%&+?'
LAYOUT='com.apple.keylayout.Spanish-ISO'
GMAIL_APP='com.google.Chrome.app.fmgjjmmmlfnkbppncabfkddbjimcfncm'
WORK='{"work_profile":{"ghosttyCommands":[{"key":"t","title":"Work thing","description":"d","command":"wk","label":"wk","icon":"ticket"}],"actionsRing":{"rings":{"ghostty":{"slots":{"12":{"ghostty":"t"}}}}}}}'

assert_status() {
	local expected=$1 actual=$2 label=$3
	if [[ "${actual}" == "${expected}" ]]; then
		pass "${label}"
	else
		fail "${label} (expected exit ${expected}, got ${actual})"
	fi
}

assert_equals() {
	local expected=$1 actual=$2 label=$3
	if [[ "${actual}" == "${expected}" ]]; then
		pass "${label}"
	else
		fail "${label} (expected ${expected}, got ${actual})"
	fi
}

make_app() {
	local dir=$1 bundle=$2 profile=$3
	mkdir -p "${RINGS}/${dir}/Profiles/${profile}/ActionIcons"
	jq -n --arg b "${bundle}" \
		'{"$type":"Loupedeck.Service.SupportedApplicationInfo, LoupedeckService",name:$b,processOrBundleName:$b}' \
		>"${RINGS}/${dir}/ApplicationInfo.json"
	jq -n --arg p "${profile}" '{
		"$type": "Loupedeck.Service.ApplicationProfile, LoupedeckService",
		name: $p,
		lastModifiedTimeUtc: "2025-01-01T00:00:00Z",
		layout: {layoutModes: [{modeName: "main", homeWorkspaceName: "W1", workspaces: [{name: "W1",
			pressPages: [{name: "P1", controls: [range(0; 8) | {controlId: ., pressAction: null, rotateAction: null}]}],
			rotatePages: []}]}], folderPages: [{name: "USERFOLDER", displayName: "Folder", description: "", controls: []}]},
		macroCommands: [{name: "USERMACRO", displayName: "Explore AI", description: "", actions: []}],
		profileActions: []
	} | .layout.layoutModes[0].workspaces[0].pressPages[0].controls[2].pressAction = "$@Generic___@Macro___USERMACRO"' \
		>"${RINGS}/${dir}/Profiles/${profile}/ProfileInfo.json"
}

profile_of() {
	printf '%s' "${RINGS}/$1/Profiles/$2/ProfileInfo.json"
}

slot() {
	jq -r --argjson id "$2" '.layout.layoutModes[0].workspaces[0].pressPages[0].controls[] | select(.controlId == $id) | .pressAction // "null"' "$1"
}

keyboard_key() {
	jq -r --arg name "$2" '.profileActions[] | select(.name == $name) | .actionParameters.parameters.keyboardKey' "$1"
}

run_sync() {
	set +e
	SYNC_OUTPUT="$(HOME="${FAKE_HOME}" python3 "${SYNC}" --spec "$1" --icons "${ICONS}" --logi-root "${LOGI}" \
		--backup-root "${BACKUPS}" --no-services --rsvg-convert "${RSVG_STUB}" "${@:2}" 2>&1)"
	SYNC_STATUS=$?
	set -e
}

# Passes the SVG through, so the tests can read what would be rendered.
printf '#!/usr/bin/env bash\nexec cat\n' >"${RSVG_STUB}"
chmod +x "${RSVG_STUB}"

echo "== spec =="
render_template "${SPEC_TEMPLATE}" >"${TMP_ROOT}/public.json"
assert_equals "chat chrome claude general ghostty gmail notion vscode" "$(jq -r '.rings | keys | join(" ")' "${TMP_ROOT}/public.json")" \
	"the spec lists the General, Ghostty, Gmail and Chat rings"
assert_equals "0" "$(jq '.ghosttyCommands | length' "${TMP_ROOT}/public.json")" \
	"without a work profile the spec carries no Ghostty commands"
assert_equals "null" "$(jq -c '.rings.ghostty.slots["12"]' "${TMP_ROOT}/public.json")" \
	"the public Ghostty ring leaves 12 o'clock to the work profile"

render_template "${SPEC_TEMPLATE}" "${WORK}" >"${TMP_ROOT}/work.json"
assert_equals '{"ghostty":"t"}' "$(jq -c '.rings.ghostty.slots["12"]' "${TMP_ROOT}/work.json")" \
	"the work profile's ring slots merge over the public layout"
assert_equals "split" "$(jq -r '.rings.ghostty.slots["3"].label' "${TMP_ROOT}/work.json")" \
	"the merge keeps the public slots"
assert_equals "true" "$(jq '.ghosttyCommands[0].work' "${TMP_ROOT}/work.json")" \
	"work Ghostty commands are flagged as work"

missing_icons=""
while IFS= read -r icon; do
	[[ -f "${ICONS}/${icon}.svg" ]] || missing_icons+=" ${icon}"
done < <(jq -r '.. | objects | .icon? // empty' "${TMP_ROOT}/work.json" | sort -u)
if [[ -z "${missing_icons}" ]]; then
	pass "every icon the layout names is vendored"
else
	fail "icons missing from ${ICONS}:${missing_icons}"
fi
assert_file_exists "${ICONS}/LICENSE" "the vendored icons carry their licence"

echo "== sync =="
make_app "@_defaultmac" "@_defaultmac" "GENERAL"
make_app "com.mitchellh.ghostty" "com.mitchellh.ghostty" "GHOSTTY"
make_app "gmail-fixture" "${GMAIL_APP}" "GMAIL"
GENERAL="$(profile_of "@_defaultmac" GENERAL)"
GHOSTTY="$(profile_of com.mitchellh.ghostty GHOSTTY)"
GMAIL="$(profile_of gmail-fixture GMAIL)"

run_sync "${TMP_ROOT}/work.json"
assert_status 0 "${SYNC_STATUS}" "sync succeeds"
assert_contains "${SYNC_OUTPUT}" "chat: com.google.Chrome.app.pommaclcbfghclhalboakcipcmmndhcj is not in Logi yet" \
	"an app missing from Logi is skipped with the fix"
assert_contains "${SYNC_OUTPUT}" "3 o'clock: replacing 'Explore AI', set outside the sync" \
	"slots set outside the sync are reported before they are replaced"

ghostty="$(slot "${GENERAL}" 0)"
assert_equals "\$@Generic___@ExecuteApplication___/Applications/Ghostty.app||" \
	"$(jq -r --arg n "${ghostty##*___}" '.macroCommands[] | select(.name == $n) | .actions | join(" ")' "${GENERAL}")" \
	"the general ring's 12 o'clock slot opens Ghostty, so its own ring follows"
assert_equals "ControlOrCommand+Control+AltOrOption+Shift+KeyT___1034___Cmd+Opt+Ctrl+Shift+T___mac-17${SEP}1966123${SEP}"$'\x14'"${SEP}${LAYOUT}" \
	"$(keyboard_key "${GHOSTTY}" "$(slot "${GHOSTTY}" 0)")" "a ghostty slot sends that command's hyper key, as Logi records it"
assert_equals "ControlOrCommand+KeyD___1034___Cmd+D___mac-2${SEP}1048584${SEP}d${SEP}${LAYOUT}" \
	"$(keyboard_key "${GHOSTTY}" "$(slot "${GHOSTTY}" 2)")" "cmd+d is encoded like Logi records it"
assert_equals "Shift+Key7___1034___Shift+7___mac-26${SEP}131074${SEP}/${SEP}${LAYOUT}" \
	"$(keyboard_key "${GMAIL}" "$(slot "${GMAIL}" 1)")" "shift+7 types / on the Spanish layout"

apps="$(slot "${GENERAL}" 6)"
apps_page="${apps##*___}"
assert_equals "\$@Generic___@OpenFolder" \
	"$(jq -r --arg n "${apps}" '.profileActions[] | select(.name == $n) | .templateActionName' "${GENERAL}")" \
	"the shared 9 o'clock slot opens a folder"
assert_equals "8" "$(jq --arg n "${apps_page}" '.layout.folderPages[] | select(.name == $n) | .controls | length' "${GENERAL}")" \
	"the folder page shares the open action's ID and holds the eight apps"
assert_equals "\$DefaultMac___PreviousApp" \
	"$(jq -r --arg n "${apps_page}" '.layout.folderPages[] | select(.name == $n) | .controls[] | select(.controlId == 4) | .pressAction' "${GENERAL}")" \
	"builtin slots reference Logi's own action"
assert_equals "$(slot "${GENERAL}" 6)" "$(slot "${GHOSTTY}" 6)" "every ring opens the same Apps folder at 9 o'clock"
assert_contains "$(jq -r '.macroCommands[].actions[]' "${GENERAL}")" \
	"\$@Generic___@ExecuteApplication___${FAKE_HOME}/Applications/Chrome Apps.localized/Gmail.app||" \
	"app launchers expand ~"

inbox="$(slot "${GMAIL}" 7)"
assert_equals "step \$@Generic___@Sleep___150 step" \
	"$(jq -r --arg n "${inbox##*___}" '.macroCommands[] | select(.name == $n) | [.actions[] | if startswith("$") then . else "step" end] | join(" ")' "${GMAIL}")" \
	"a sequence becomes a macro with a delay between its keys"

assert_equals "Explore AI" "$(jq -r '.macroCommands[] | select(.name == "USERMACRO") | .displayName' "${GENERAL}")" \
	"macros made outside the sync are kept"
assert_equals "1" "$(jq '[.layout.folderPages[] | select(.name == "USERFOLDER")] | length' "${GENERAL}")" \
	"folders made outside the sync are kept"

apps_icon="${GENERAL%/*}/ActionIcons/${apps}.ict"
assert_file_exists "${apps_icon}" "each slot gets an icon file named after its action"
assert_equals "apps|EB Garamond" "$(jq -r '.items[] | select(.itemType == "Text") | "\(.text)|\(.fontName)"' "${apps_icon}")" \
	"icons carry the slot label in EB Garamond"
assert_contains "$(jq -r '.items[] | select(.itemType == "Image") | .image | @base64d' "${apps_icon}")" \
	'stroke="#AFA9EC"' "folder slots are tinted with the folder accent"
assert_contains "$(jq -r '.items[] | select(.itemType == "Image") | .image | @base64d' \
	"${GHOSTTY%/*}/ActionIcons/$(slot "${GHOSTTY}" 0).ict")" \
	'stroke="#F0997B"' "work slots are tinted with the work accent"
assert_contains "$(jq -r '.items[] | select(.itemType == "Image") | .image | @base64d' "${apps_icon}")" \
	'<circle cx="96" cy="96" r="80" fill="#000000"/>' "the icon image carries its own dark disc, short of the edge"
assert_equals "true" "$(jq '.items[] | select(.itemType == "Image") | .area.isFullScreen' "${apps_icon}")" \
	"the icon image spans the slot"
assert_equals "4289702380" "$(jq '.backgroundColor' "${apps_icon}")" \
	"the hover background is the slot accent (folder purple)"
assert_equals "4293958011" "$(jq '.backgroundColor' "${GHOSTTY%/*}/ActionIcons/$(slot "${GHOSTTY}" 0).ict")" \
	"work slots hover in the work accent"
assert_equals "4278879487" "$(jq '.backgroundColor' "${GENERAL%/*}/ActionIcons/${ghostty}.ict")" \
	"plain slots hover in focus-ring blue"
apps_tile="${GENERAL%/*}/ActionImages/${apps}.png"
assert_file_exists "${apps_tile}" "each slot also gets an Options+ action image named after its action"
assert_contains "$(cat "${apps_tile}")" '<circle cx="96" cy="96" r="80" fill="#000000"/>' \
	"the action image is the same disc"
assert_file_exists "${BACKUPS}" "touched app folders are backed up first"

echo "== idempotency and drift =="
before="$(cksum "${GENERAL}" "${GHOSTTY}" "${GMAIL}")"
run_sync "${TMP_ROOT}/work.json"
assert_contains "${SYNC_OUTPUT}" "Actions Rings are up to date." "a second sync changes nothing"
assert_equals "${before}" "$(cksum "${GENERAL}" "${GHOSTTY}" "${GMAIL}")" "a second sync leaves the files byte for byte"

jq '.rings.ghostty.slots["3"].label = "split →"' "${TMP_ROOT}/work.json" >"${TMP_ROOT}/relabel.json"
run_sync "${TMP_ROOT}/relabel.json" --dry-run
assert_contains "${SYNC_OUTPUT}" "ghostty: would update" "a dry run reports the change"
assert_equals "${before}" "$(cksum "${GENERAL}" "${GHOSTTY}" "${GMAIL}")" "a dry run writes nothing"

work_slot="$(slot "${GHOSTTY}" 0)"
run_sync "${TMP_ROOT}/public.json"
assert_equals "null" "$(slot "${GHOSTTY}" 0)" "dropping the work profile empties its slot"
assert_equals "0" "$(jq '[.profileActions[] | select(.displayName == "wk")] | length' "${GHOSTTY}")" \
	"actions the sync no longer needs are removed"
assert_file_absent "${GHOSTTY%/*}/ActionIcons/${work_slot}.ict" "their icons are removed too"
assert_file_absent "${GHOSTTY%/*}/ActionImages/${work_slot}.png" "and so are their ring images"

echo "== invalid specs =="
before="$(cksum "${GENERAL}" "${GHOSTTY}" "${GMAIL}")"
jq '.rings.gmail.slots["12"].keys = "f13"' "${TMP_ROOT}/work.json" >"${TMP_ROOT}/bad-key.json"
run_sync "${TMP_ROOT}/bad-key.json"
assert_status 2 "${SYNC_STATUS}" "an unknown key is a spec error"
assert_contains "${SYNC_OUTPUT}" "unknown key 'f13'" "the error names the key"

jq '.rings.gmail.slots["9"] = {label: "x", icon: "inbox", keys: "x"}' "${TMP_ROOT}/work.json" >"${TMP_ROOT}/clash.json"
run_sync "${TMP_ROOT}/clash.json"
assert_status 2 "${SYNC_STATUS}" "a ring slot clashing with a shared slot is a spec error"

jq '.rings.gmail.slots["12"].icon = "no-such-icon"' "${TMP_ROOT}/work.json" >"${TMP_ROOT}/bad-icon.json"
run_sync "${TMP_ROOT}/bad-icon.json"
assert_status 2 "${SYNC_STATUS}" "a missing icon is a spec error"

jq '.rings.gmail.slots["12"].app = "/Applications/X.app"' "${TMP_ROOT}/work.json" >"${TMP_ROOT}/two-actions.json"
run_sync "${TMP_ROOT}/two-actions.json"
assert_status 2 "${SYNC_STATUS}" "a slot with two actions is a spec error"
assert_equals "${before}" "$(cksum "${GENERAL}" "${GHOSTTY}" "${GMAIL}")" "spec errors write nothing"

cp -R "${RINGS}/gmail-fixture/Profiles/GMAIL" "${RINGS}/gmail-fixture/Profiles/GMAIL2"
run_sync "${TMP_ROOT}/work.json"
assert_status 1 "${SYNC_STATUS}" "an app with two Logi profiles is refused"
rm -rf "${RINGS}/gmail-fixture/Profiles/GMAIL2"

if command -v rsvg-convert >/dev/null 2>&1; then
	set +e
	png_output="$(HOME="${FAKE_HOME}" python3 "${SYNC}" --spec "${TMP_ROOT}/work.json" --icons "${ICONS}" \
		--logi-root "${LOGI}" --backup-root "${BACKUPS}" --no-services 2>&1)"
	set -e
	assert_contains "${png_output}" "Actions Rings updated." "with rsvg-convert the sync renders PNG icons"
	assert_equals "True" "$(python3 -c 'import base64, json, sys
items = json.load(open(sys.argv[1]))["items"]
image = next(i["image"] for i in items if i["itemType"] == "Image")
print(base64.b64decode(image).startswith(b"\x89PNG"))' "${apps_icon}")" \
		"icons are PNG when rsvg-convert is available"
	assert_equals "192x192" "$(python3 -c 'import struct, sys
data = open(sys.argv[1], "rb").read()
assert data.startswith(b"\x89PNG")
print("%dx%d" % struct.unpack(">II", data[16:24]))' "${apps_tile}")" \
		"ring images are 192 px PNGs like the ones Options+ writes"
fi

echo "== apply hook =="
assert_contains "$(render_for darwin "" desktop "${HOOK}")" '.local/bin/dotfiles-actions-ring-sync' \
	"a macOS desktop runs the sync on apply"
assert_equals "" "$(render_for darwin "" server "${HOOK}")" "a macOS server has no ring hook"
assert_equals "" "$(render_for linux ubuntu desktop "${HOOK}")" "Linux has no ring hook"
assert_contains "$(render_for linux ubuntu desktop "${SOURCE_DIR}/.chezmoiignore")" \
	'.local/bin/dotfiles-actions-ring-sync' "Linux does not receive the sync command"

finish_tests
