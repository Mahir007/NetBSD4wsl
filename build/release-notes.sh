#!/bin/sh
# release-notes.sh TAG REPO_URL [SHA256_FILE...]: prints the release notes for
# TAG as Markdown. Run it in the repository, with TAG's message fetched. The
# .sha256 files name the files the release ships.
set -eu
tag=$1
repo=$2
shift 2

# One line per kind of file the release ships: a glob, its system, and its
# link text, or - for the file's name. The download table's rows and links
# follow this order.
FILES='*.zip Windows -
*.wsl Windows -'

# row SYSTEM: the system's name in the download table.
row() {
	case $1 in
	Windows) echo 'Windows 11 (x64)' ;;
	*) echo "$1" ;;
	esac
}

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tab=$(printf '\t')
version=${tag#v}

# emit TEXT: prints a part of the notes, a blank line after the one before.
emit() {
	[ -n "$1" ] || return 0
	[ ! -f "$tmp/emitted" ] || echo
	printf '%s\n' "$1"
	: > "$tmp/emitted"
}

case $version in
*-*)
	emit "> [!WARNING]
> This is a pre-release, for trying things out before ${version%%-*} is final. Please report problems in [Issues]($repo/issues)."
	;;
esac

if [ "$(git cat-file -t "refs/tags/$tag")" = tag ]; then
	emit "$(git for-each-ref --format='%(contents)' "refs/tags/$tag" |
		sed '/^-----BEGIN [A-Z ]*SIGNATURE-----$/,$d' | sed '1d' | sed '/./,$!d')"
fi

# The files, one per line: the index of their kind in FILES, system, link
# text and name, sorted in the table's order.
for f in "$@"; do
	tr -d '\r' < "$f" | sed 's/^[0-9a-fA-F]\{64\} [ *]//'
done > "$tmp/names"
while read -r name; do
	i=0
	while read -r glob system text; do
		i=$((i + 1))
		# shellcheck disable=SC2254 # the glob is a pattern
		case $name in
		$glob)
			printf '%s\t%s\t%s\t%s\n' "$i" "$system" "$text" "$name"
			continue 2
			;;
		esac
	done <<EOF
$FILES
EOF
	die "$name matches no kind of file in release-notes.sh"
done < "$tmp/names" > "$tmp/unsorted"
LC_ALL=C sort -t "$tab" -k1,1n -k4,4 "$tmp/unsorted" > "$tmp/files"
systems=$(awk -F '\t' '!seen[$2]++ { print $2 }' "$tmp/files")

if [ -s "$tmp/files" ]; then
	table='| System | Download |
|---|---|'
	for system in $systems; do
		links=$(awk -F '\t' -v sys="$system" -v base="$repo/releases/download/$tag" '
			$2 == sys { printf "%s[%s](%s/%s)", (n++ ? " · " : ""), ($3 == "-" ? $4 : $3), base, $4 }' \
			"$tmp/files")
		table="$table
| $(row "$system") | $links |"
	done
	readme=$repo/blob/$tag/README.md
	heading=$(git show "$tag:README.md" 2>/dev/null |
		sed -n 's/^###\{0,1\} \(.*\)$/\1/p' | sed 's/[ #]*$//' |
		grep -i -E 'quick ?start|install|download' | head -n 1 || true)
	if [ -n "$heading" ]; then
		anchor=$(printf '%s' "$heading" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9 _-]//g; s/ /-/g')
		install="For how to install it, see [$heading]($readme#$anchor) in the README."
	else
		install="For how to install it, see the [README]($readme)."
	fi
	emit "## Download

$table

$install"
fi

# A pre-release lists the commits since the previous tag, a final release
# those since the previous final release.
case $version in
*-*) prev=$(git describe --tags --abbrev=0 --match 'v[0-9]*' "$tag^" 2>/dev/null || true) ;;
*) prev=$(git describe --tags --abbrev=0 --match 'v[0-9]*' --exclude 'v*-*' "$tag^" 2>/dev/null || true) ;;
esac
if [ -n "$prev" ]; then
	changelog="**Full changelog:** [$prev...$tag]($repo/compare/$prev...$tag)"
else
	changelog="**Full changelog:** [all commits]($repo/commits/$tag)"
fi
git log --reverse --no-merges --format='%H%x1f%s%x1f%b%x1e' "${prev:+$prev..}$tag" > "$tmp/log"
emit "$(awk -v repo="$repo" -v changelog="$changelog" '
BEGIN {
	RS = "\036"
	FS = "\037"
	types = " feat fix perf docs refactor style test ci build chore revert "
	split("breaking feat fix perf docs", order, " ")
	title["breaking"] = "⚠️ Breaking changes"
	title["feat"] = "✨ Features"
	title["fix"] = "🐛 Fixes"
	title["perf"] = "⚡ Performance"
	title["docs"] = "📖 Documentation"
}

function link(i) {
	return " ([`" substr(shas[i], 1, 7) "`](" repo "/commit/" shas[i] "))"
}

function entry(i, scope, text) {
	return "- " (scope != "" ? "**" scope ":** " : "") toupper(substr(text, 1, 1)) substr(text, 2) link(i) "\n"
}

# breaking(body): the text of the BREAKING CHANGE footer in body, which ends
# at the next footer.
function breaking(body,    lines, m, k, on, text) {
	m = split(body, lines, "\n")
	for (k = 1; k <= m; k++) {
		if (!on && lines[k] ~ /^BREAKING[ -]CHANGE: /) {
			on = 1
			text = lines[k]
			sub(/^BREAKING[ -]CHANGE: /, "", text)
		} else if (on) {
			if (lines[k] ~ /^[A-Za-z][A-Za-z-]*(: | #)/ || lines[k] ~ /^BREAKING CHANGE: /)
				break
			text = text " " lines[k]
		}
	}
	gsub(/[ \t]+/, " ", text)
	sub(/^ /, "", text)
	sub(/ $/, "", text)
	return text
}

{
	sha = $1
	sub(/^\n+/, "", sha)
	if (sha == "")
		next
	n++
	shas[n] = sha
	subjects[n] = $2
	bodies[n] = $3
}

END {
	# A revert and the commit it reverts both drop out. Newest first, so a
	# revert of a revert takes the revert out and leaves the original in.
	for (i = n; i >= 1; i--) {
		if (dropped[i] || !match(bodies[i], /This reverts commit [0-9a-f]+/))
			continue
		target = substr(bodies[i], RSTART + 20, RLENGTH - 20)
		if (length(target) < 7)
			continue
		for (j = i - 1; j >= 1; j--)
			if (!dropped[j] && index(shas[j], target) == 1) {
				dropped[i] = dropped[j] = 1
				break
			}
	}

	for (i = 1; i <= n; i++) {
		if (dropped[i])
			continue
		s = subjects[i]
		type = scope = desc = ""
		bang = 0
		if (match(s, /^[A-Za-z]+(\([^()]*\))?!?: /)) {
			head = substr(s, 1, RLENGTH - 2)
			desc = substr(s, RLENGTH + 1)
			if (head ~ /!$/) {
				bang = 1
				head = substr(head, 1, length(head) - 1)
			}
			if (p = index(head, "(")) {
				scope = substr(head, p + 1, length(head) - p - 1)
				head = substr(head, 1, p - 1)
			}
			head = tolower(head)
			if (desc != "" && index(types, " " head " "))
				type = head
		}
		if (type == "") {
			untyped = 1
			other[++others] = "- " s link(i)
			continue
		}
		text = breaking(bodies[i])
		if (bang || text != "")
			listed["breaking"] = listed["breaking"] entry(i, scope, text != "" ? text : desc)
		else if (type ~ /^(feat|fix|perf|docs)$/ && !(type == "docs" && tolower(scope) == "contributing"))
			listed[type] = listed[type] entry(i, scope, desc)
		else
			other[++others] = "- " s link(i)
	}

	print "## What\047s changed"
	for (k = 1; k <= 5; k++)
		if (listed[order[k]] != "") {
			printf "\n### %s\n\n%s", title[order[k]], listed[order[k]]
			headed = 1
		}
	if (!headed && !untyped)
		printf "\nNo user-facing changes.\n"
	if (others) {
		printf "\n<details>\n<summary>🧰 Other changes (%d)</summary>\n\n", others
		for (k = 1; k <= others; k++)
			print other[k]
		printf "\n</details>\n"
	}
	printf "\n%s\n", changelog
}' "$tmp/log")"

if [ -s "$tmp/files" ]; then
	checks=
	for system in $systems; do
		case $system in
		Windows) label='Windows, in PowerShell:' lang=powershell ;;
		macOS) label='macOS:' lang=sh ;;
		*) label="$system:" lang=sh ;;
		esac
		lines=$(awk -F '\t' -v sys="$system" '$2 == sys { print $4 }' "$tmp/files" |
			while read -r name; do
				case $system in
				Windows) printf '%s\n' "\$hash, \$file = (Get-Content '$name.sha256') -split '\\s+'; (Get-FileHash \$file).Hash -eq \$hash" ;;
				macOS) printf '%s\n' "shasum -a 256 -c '$name.sha256'" ;;
				*) printf '%s\n' "sha256sum -c '$name.sha256'" ;;
				esac
			done)
		checks="$checks
$label

\`\`\`$lang
$lines
\`\`\`
"
	done
	emit "<details>
<summary>🔒 SHA-256</summary>

Download the file's \`.sha256\` too, and run its line in the folder with both. It prints \`OK\` or \`True\` if the file is intact.
$checks
</details>"
fi
