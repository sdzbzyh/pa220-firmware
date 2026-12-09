#!/bin/sh
#
# Upload every file of a directory to an existing GitHub release, robust
# against GitHub's secondary rate limits on many uploads:
# skip files the release already has, upload in small batches, back off and
# retry on failure, finish only when the release has every file.
#
#   openwrt/ci/release-upload.sh <repo> <tag> <dir>
#
# Needs GH_TOKEN. Exit 0 = all files are assets of the release.
#
repo=${1:?repo}
tag=${2:?tag}
dir=${3:?dir}
batch=${PA220_UPLOAD_BATCH:-10}
rounds=${PA220_UPLOAD_ROUNDS:-30}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

id=$(gh api "repos/$repo/releases/tags/$tag" --jq .id) || exit 1
ls "$dir" | sort > "$tmp/want"
want=$(wc -l < "$tmp/want")

r=0
while :; do
	gh api --paginate "repos/$repo/releases/$id/assets?per_page=100" --jq '.[].name' \
		| sort > "$tmp/have" || : > "$tmp/have"
	comm -23 "$tmp/want" "$tmp/have" > "$tmp/todo"
	n=$(wc -l < "$tmp/todo")
	echo "$tag: $((want - n))/$want uploaded"
	[ "$n" = 0 ] && exit 0
	r=$((r + 1))
	if [ $r -gt "$rounds" ]; then
		echo "$tag: giving up, $n files missing" >&2
		exit 1
	fi
	if [ $r -gt 1 ]; then w=$((r * 20)); [ $w -gt 120 ] && w=120; sleep $w; fi
	split -l "$batch" "$tmp/todo" "$tmp/b."
	for b in "$tmp"/b.*; do
		set --
		while read -r f; do set -- "$@" "$dir/$f"; done < "$b"
		rm -f "$b"
		if ! gh release upload -R "$repo" --clobber "$tag" "$@" 2> "$tmp/err"; then
			echo "upload error: $(tail -c 300 "$tmp/err" | tr '\n' ' ')" >&2
			rm -f "$tmp"/b.*
			break
		fi
	done
done
