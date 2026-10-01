#!/usr/bin/env bash
# Stage first; replace managed directories only with an explicitly stopped JVM.
set -euo pipefail
umask 077

if (($# != 3)); then
	printf 'usage: deploy-serverpack.sh DIR URL ASSET\n' >&2
	exit 2
fi
dir=$1 url=$2 asset=$3
if [[ ! $url =~ ^https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/releases/download/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+-serverpack\.zip$ || ! $asset =~ ^[A-Za-z0-9._-]+-serverpack\.zip$ || ${url##*/} != "$asset" ]]; then
	printf 'error: expected a GitHub release serverpack URL and matching asset name\n' >&2
	exit 2
fi
[[ -d $dir && ! -L $dir ]] || {
	printf 'error: server directory is absent or a symlink\n' >&2
	exit 1
}
dir=$(cd -P -- "$dir" && pwd)
marker=$dir/.shelfmd-pack-transaction
[[ ! -e $marker && ! -L $marker ]] || {
	printf 'error: interrupted pack transaction; recover %s before starting or deploying\n' "$marker" >&2
	exit 1
}
managed=(mods config defaultconfigs kubejs tacz DiscordIntegration-Data)

if [[ -n ${TFGM_PACK_STAGE:-} ]]; then
	tmp=$TFGM_PACK_STAGE
	[[ $tmp == "$dir"/.deploy-serverpack.* && ${tmp#"$dir"/} != */* && -d $tmp && ! -L $tmp && -f $tmp/serverpack.zip && ! -L $tmp/serverpack.zip ]] || {
		printf 'error: invalid prepared serverpack directory\n' >&2
		exit 1
	}
else
	tmp=$(mktemp -d -- "$dir/.deploy-serverpack.XXXXXXXX")
	# Keep staging on failure for diagnosis; no existing server files are touched.
	curl --fail --silent --show-error --location --retry 3 -o "$tmp/serverpack.zip" "$url"
fi
stage=$tmp/staged
[[ ! -e $stage && ! -L $stage ]] || {
	printf 'error: stage already contains extracted content\n' >&2
	exit 1
}
mkdir -- "$stage"
bsdtar -tf "$tmp/serverpack.zip" >"$tmp/entries"
bsdtar -tvf "$tmp/serverpack.zip" >"$tmp/types"
# Restrict archive names before extraction, including unselected entries. This
# rejects absolute paths, traversal, control characters and ambiguous listings.
while IFS= read -r path; do
	[[ -n $path && ! $path =~ [[:cntrl:]] && $path != /* && $path != *\\* ]] || {
		printf 'error: unsafe archive entry\n' >&2
		exit 1
	}
	canonical=${path%/}
	case /$canonical/ in */../* | */./* | *//*)
		printf 'error: non-canonical archive entry\n' >&2
		exit 1
		;;
	esac
done <"$tmp/entries"
while IFS= read -r entry; do
	[[ ${entry:0:1} == - || ${entry:0:1} == d ]] || {
		printf 'error: archive contains a link or special file\n' >&2
		exit 1
	}
done <"$tmp/types"
# Only managed directories enter the installation tree, never worlds, launchers,
# server.properties or archive-supplied host credentials.
selected=()
for name in "${managed[@]}"; do
	while IFS= read -r path; do
		if [[ $path == "$name" || $path == "$name/" || $path == "$name/"* ]]; then
			selected+=("$name")
			break
		fi
	done <"$tmp/entries"
done
((${#selected[@]})) || {
	printf 'error: serverpack has no managed directories\n' >&2
	exit 1
}
# Use only fixed directory patterns, not archive-supplied filenames as patterns.
# Mod filenames can contain brackets, parentheses, apostrophes and Unicode.
extract_args=()
for name in "${selected[@]}"; do
	extract_args+=(--include "$name" --include "$name/*")
done
bsdtar -xf "$tmp/serverpack.zip" -C "$stage" "${extract_args[@]}"
[[ -z $(find "$stage" -type l -print -quit) && -d $stage/mods && -n $(find "$stage/mods" -type f -print -quit) ]] || {
	printf 'error: serverpack must contain regular mods files and no links\n' >&2
	exit 1
}
if [[ ${TFGM_PACK_STAGE_ONLY:-0} == 1 ]]; then
	# Re-extract and revalidate the retained archive during the offline install.
	rm -rf -- "$stage"
	printf '%s\n' "$tmp"
	exit 0
fi
[[ ${TFGM_PACK_OFFLINE:-0} == 1 ]] || {
	printf 'error: offline installation required; use the root just kube deploy workflow (graceful stop, cold backup, then installation)\n' >&2
	exit 1
}
tag=${TFGM_PACK_RELEASE_TAG:-}
[[ $tag =~ ^[A-Za-z0-9._-]+$ ]] || {
	printf 'error: validated release tag required\n' >&2
	exit 1
}
for name in "${selected[@]}"; do
	[[ -d $stage/$name && ! -L $stage/$name && ! -L $dir/$name && (! -e $dir/$name || -d $dir/$name) ]] || {
		printf 'error: managed path is not a real directory: %s\n' "$name" >&2
		exit 1
	}
done
# Preserve the original host-owned settings/link files; other configuration
# follows the release so packaged fixes are not shadowed by historical config.
preserved=(config/Discord-Integration.toml config/bluemap/core.conf
	config/bluemap/webapp.conf DiscordIntegration-Data/Messages.toml
	DiscordIntegration-Data/LinkedPlayers.json)
for name in "${preserved[@]}"; do
	folder=${name%%/*}
	current=$dir/$name
	[[ -d $stage/$folder && (-e $current || -L $current) ]] || continue
	if [[ -L $current || -L $dir/$folder || -L ${current%/*} ]]; then
		printf 'error: host setting is a symlink: %s\n' "$name" >&2
		exit 1
	fi
	[[ -f $current ]] || continue
	target=$stage/$name
	[[ ! -e $target || -f $target ]] || {
		printf 'error: packaged setting is not a file: %s\n' "$name" >&2
		exit 1
	}
	mkdir -p -- "${target%/*}"
	cp -p -- "$current" "$target"
done
[[ ! -L $dir/.shelfmd-release-tag && (! -e $dir/.shelfmd-release-tag || -f $dir/.shelfmd-release-tag) ]] || {
	printf 'error: invalid existing release marker\n' >&2
	exit 1
}
mkdir -- "$tmp/old" "$tmp/original" "$tmp/failed"
for name in "${selected[@]}"; do
	[[ ! -e $dir/$name ]] || : >"$tmp/original/$name"
done
if [[ -e $dir/.shelfmd-release-tag ]]; then
	cp -p -- "$dir/.shelfmd-release-tag" "$tmp/old-release-tag"
fi
printf '%s\n' "${selected[@]}" >"$tmp/managed"
printf '%s\n' "$tag" >"$tmp/new-release-tag"
# Atomic marker creation precedes any swap. Each rename is atomic on this
# filesystem; the whole multi-directory install is NOT globally atomic. The
# offline JVM and persistent launch guard provide the transaction boundary.
mv -T -- "$tmp" "$marker"
tmp=$marker
stage=$marker/staged
rollback() {
	local rc=$? failed=0 name index
	trap - EXIT HUP INT TERM
	for ((index = ${#selected[@]} - 1; index >= 0; index--)); do
		name=${selected[index]}
		if [[ -e $marker/old/$name ]]; then
			if [[ -e $dir/$name ]]; then
				mv -T -- "$dir/$name" "$marker/failed/$name" || {
					failed=1
					continue
				}
			fi
			mv -T -- "$marker/old/$name" "$dir/$name" || failed=1
		elif [[ ! -e $marker/original/$name && ! -e $stage/$name && -e $dir/$name ]]; then
			mv -T -- "$dir/$name" "$marker/failed/$name" || failed=1
		fi
	done
	if [[ -e $marker/old-release-tag ]]; then
		cp -p -- "$marker/old-release-tag" "$marker/restored-release-tag" && mv -T -- "$marker/restored-release-tag" "$dir/.shelfmd-release-tag" || failed=1
	else
		rm -f -- "$dir/.shelfmd-release-tag" || failed=1
	fi
	# Flush restored names before clearing the persistent launch guard.
	sync -f "$dir" || failed=1
	if ((failed)); then
		printf 'CRITICAL: rollback incomplete; keep JVM stopped and recover %s (old, staged, failed)\n' "$marker" >&2
	else
		# Retain recovery content even after a successful rollback; removing the
		# pending name is the atomic boundary that permits the old tree to boot.
		mv -T -- "$marker" "$dir/.shelfmd-pack-rolled-back.${RANDOM}.${RANDOM}" || {
			printf 'CRITICAL: could not clear transaction guard; keep JVM stopped\n' >&2
		}
	fi
	((rc != 0)) || rc=1
	exit "$rc"
}
trap rollback EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
# Persist the pending marker before the first managed-directory rename.
sync -f "$dir"
for name in "${selected[@]}"; do
	if [[ -e $dir/$name ]]; then mv -T -- "$dir/$name" "$marker/old/$name"; fi
	mv -T -- "$stage/$name" "$dir/$name"
done
# Publish the tag only after every managed directory is installed.
mv -T -- "$marker/new-release-tag" "$dir/.shelfmd-release-tag"
# Flush installed data and the published tag before clearing the launch guard.
sync -f "$dir"
# Retain the old directories for explicit recovery, outside the pending name.
mv -T -- "$marker" "$dir/.shelfmd-pack-completed.${RANDOM}.${RANDOM}"
trap - EXIT HUP INT TERM
printf 'installed: %s from %s (offline, atomic per-directory renames)\n' "${selected[*]}" "$asset"
