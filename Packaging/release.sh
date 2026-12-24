#!/bin/zsh
# Publishes the version from Packaging/version.
# Usage: ./Packaging/release.sh [--rehearse]
#
# GitHub has tested the commit already. Here the app is built and signed, because the certificate stays on this Mac. The archive
# waits in a draft, clean Macs try it there, with a hand that clicks and a meter that listens, and the release is that draft,
# published. A rehearsal does everything but the last step.
set -euo pipefail
cd "${0:A:h}/.."

repository="LUTIISS/ricasso-app"
version=$(cat Packaging/version)
tag="v$version"
notes="Packaging/notes/$version.md"

fail() { echo "Not released: $1" >&2; exit 1; }
sum() { shasum -a 256 < "$1" | cut -d ' ' -f 1; }

# What people get has to be a commit that is on GitHub, and a version nobody has yet.
[[ -f "$notes" ]] || fail "there is no $notes."
[[ -z "$(git status --porcelain)" ]] || fail "there are changes that are not committed."
git fetch --quiet origin main
commit=$(git rev-parse HEAD)
[[ "$commit" == "$(git rev-parse origin/main)" ]] || fail "this commit is not the one on GitHub."
state=$(gh release view "$tag" --repo "$repository" --json isDraft --jq .isDraft 2> /dev/null || echo none)
[[ "$state" != false ]] || fail "$tag is out already, raise Packaging/version."

# The page with its test and the texts may go on changing after a rehearsal, because nothing of them is in the app. The release
# is then the commit that has been tried, not the latest one.
if [[ -f dist/tried ]]; then
    tried=$(cut -d ' ' -f 1 dist/tried)
    beside=(':!site' ':!images' ':!*.md' ':!Packaging/site.sh' ':!Packaging/release.sh' ':!Tests/RicassoSystemTests/SiteTests.swift')
    if git diff --quiet "$tried" "$commit" -- . "${beside[@]}" 2> /dev/null; then commit="$tried"; fi
fi

# Which archive this is, and of which commit.
mark() { echo "$commit $(sum dist/Ricasso.zip)"; }

# Waits for a run on GitHub. Machines with macOS are rare at times, and a job that gets none within a quarter of an hour is
# cancelled there. Such a one is started again. What has failed has failed.
passes() {
    local jobs
    for _ in {1..12}; do
        gh run watch "$1" --repo "$repository" --exit-status --interval 30 > /dev/null 2>&1 && return 0
        jobs=$(gh run view "$1" --repo "$repository" --json status,jobs --jq '.status + ": " + ([.jobs[].conclusion] | join(" "))' || true)
        # The connection has broken off, and the run goes on.
        [[ "$jobs" == "completed: "* ]] || { sleep 60; continue; }
        [[ "$jobs" == *cancelled* && "$jobs" != *failure* && "$jobs" != *timed_out* ]] || return 1
        echo "No machine was free, asking again."
        gh run rerun "$1" --repo "$repository" --failed > /dev/null
        sleep 60
    done
    return 1
}

if [[ ! -f dist/tried || "$(cat dist/tried)" != "$(mark)" ]]; then
    tested=$(gh run list --repo "$repository" --workflow ci.yml --commit "$commit" --limit 1 --json conclusion --jq '.[0].conclusion')
    [[ "$tested" == success ]] || fail "CI has not passed on this commit. If it was not started for it: gh workflow run ci.yml -R $repository"
    ./Packaging/build.sh

    # The archive is checked the way people get it: unpacked, somewhere else.
    place=$(mktemp -d)
    trap 'rm -rf "$place"' EXIT
    unzip -q dist/Ricasso.zip -d "$place"
    app="$place/Ricasso.app"
    codesign --verify --strict "$app" || fail "the signature is broken."
    # With another certificate macOS would ask everybody for all permissions again, and the installed apps would refuse the update.
    [[ "$(codesign -dr - "$app" 2>&1)" == *"$(sed -n 's/^certificate=//p' Tests/CleanMac/walk.sh)"* ]] || fail "the app is not signed with the certificate of the releases."
    [[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "$version" ]] || fail "the app has another version."
    # Nobody needs to know what this Mac looks like inside.
    if grep -rqa "$HOME" "$app"; then fail "the app contains paths of this Mac."; fi

    [[ "$state" == none ]] || gh release delete "$tag" --repo "$repository" --yes
    gh release create "$tag" dist/Ricasso.zip dist/Ricasso-old.zip --repo "$repository" --draft --target "$commit" --title "V $version" --notes-file "$notes" > /dev/null
    run=$(gh workflow run clean-mac.yml --repo "$repository" -f draft="$tag" | grep -oE '[0-9]+$')
    echo "Trying it on clean Macs: https://github.com/$repository/actions/runs/$run"
    passes "$run" || fail "a clean Mac has found something: https://github.com/$repository/actions/runs/$run"
    mark > dist/tried
fi

if [[ "${1:-}" == "--rehearse" ]]; then
    echo "Everything is ready to release $version."
    exit 0
fi

# The one with the old number was for the clean Macs only.
gh release delete-asset "$tag" Ricasso-old.zip --repo "$repository" --yes 2> /dev/null || true
gh release edit "$tag" --repo "$repository" --draft=false --latest --target "$commit" --notes-file "$notes" > /dev/null

# And what people download is what was built here.
curl -fsSL "https://github.com/$repository/releases/download/$tag/Ricasso.zip" -o dist/downloaded.zip
[[ "$(sum dist/Ricasso.zip)" == "$(sum dist/downloaded.zip)" ]] || fail "the download is not the archive that was built."
echo "Released $version: https://github.com/$repository/releases/tag/$tag"
