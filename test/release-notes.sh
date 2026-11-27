#!/bin/sh
# Tests build/release-notes.sh against a temporary repository:
#   sh test/release-notes.sh
set -u
notes=$(cd "$(dirname "$0")/.." && pwd)/build/release-notes.sh
repo=https://github.com/o/r
failed=0

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Keep the user's git settings, such as signing, out of the repository.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
cd "$tmp" || exit 1
git init -q -b main

# check NAME EXPECTED ACTUAL
check() {
	if [ "$2" = "$3" ]; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		printf '%s\n' "$2" > "$tmp/expected"
		printf '%s\n' "$3" > "$tmp/actual"
		diff -u "$tmp/expected" "$tmp/actual" | sed 's/^/     /'
		failed=1
	fi
}

# commit SUBJECT [BODY]: commits a change and prints its hash.
commit() {
	echo "$1" >> log.txt
	git add -A
	git commit -q -m "$1" ${2:+-m "$2"}
	git rev-parse HEAD
}

# link SHA: the link an entry ends with.
link() {
	# shellcheck disable=SC2016 # Markdown's backticks
	printf '([`%s`](%s/commit/%s))' "$(printf %s "$1" | cut -c1-7)" "$repo" "$1"
}

# sha256 VERSION: writes the .sha256 files for VERSION's archives and prints
# their paths.
sha256() {
	mkdir -p "dist-$1"
	for f in "NetBSD-$1.zip" "NetBSD-$1.wsl"; do
		echo "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  $f" > "dist-$1/$f.sha256"
		echo "dist-$1/$f.sha256"
	done
}

printf '# Project\n\n## Requirements\n\n## Install\n\n## Usage\n' > README.md
first=$(commit 'Add the project')
git tag -a v1.0.0 -m v1.0.0

feat=$(commit 'feat(vmctl): add a thing')
fix=$(commit 'fix: handle the edge')
docs=$(commit 'docs: explain the thing')
contributing=$(commit 'docs(contributing): describe the build')
ci=$(commit 'ci: pin actionlint')
perf=$(commit 'perf: boot faster')
bang=$(commit 'feat!: drop the old flag')
footer=$(commit 'refactor(build): rework the scripts' 'BREAKING CHANGE: the build needs
Alpine 3.24 now.

Refs: #12')
untyped=$(commit 'Tidy the scripts')
reverted=$(commit 'feat: add something')
commit 'revert: feat: add something' "This reverts commit $reverted." > /dev/null
git checkout -q -b topic
topic=$(commit 'fix(shell): keep the exit code')
git checkout -q main
git merge -q --no-ff -m 'Merge branch topic' topic
git tag -a v1.1.0-beta.1 -m v1.1.0-beta.1 -m 'Try the new thing.

It replaces the old one.'

# shellcheck disable=SC2046 # one argument per file
check "writes every part of a pre-release" "> [!WARNING]
> This is a pre-release, for trying things out before 1.1.0 is final. Please report problems in [Issues]($repo/issues).

Try the new thing.

It replaces the old one.

## Download

| System | Download |
|---|---|
| Windows 11 (x64) | [NetBSD-1.1.0-beta.1+abc1234.zip]($repo/releases/download/v1.1.0-beta.1/NetBSD-1.1.0-beta.1+abc1234.zip) · [NetBSD-1.1.0-beta.1+abc1234.wsl]($repo/releases/download/v1.1.0-beta.1/NetBSD-1.1.0-beta.1+abc1234.wsl) |

For how to install it, see [Install]($repo/blob/v1.1.0-beta.1/README.md#install) in the README.

## What's changed

### ⚠️ Breaking changes

- Drop the old flag $(link "$bang")
- **build:** The build needs Alpine 3.24 now. $(link "$footer")

### ✨ Features

- **vmctl:** Add a thing $(link "$feat")

### 🐛 Fixes

- Handle the edge $(link "$fix")
- **shell:** Keep the exit code $(link "$topic")

### ⚡ Performance

- Boot faster $(link "$perf")

### 📖 Documentation

- Explain the thing $(link "$docs")

<details>
<summary>🧰 Other changes (3)</summary>

- docs(contributing): describe the build $(link "$contributing")
- ci: pin actionlint $(link "$ci")
- Tidy the scripts $(link "$untyped")

</details>

**Full changelog:** [v1.0.0...v1.1.0-beta.1]($repo/compare/v1.0.0...v1.1.0-beta.1)

<details>
<summary>🔒 SHA-256</summary>

Download the file's \`.sha256\` too, and run its line in the folder with both. It prints \`OK\` or \`True\` if the file is intact.

Windows, in PowerShell:

\`\`\`powershell
\$hash, \$file = (Get-Content 'NetBSD-1.1.0-beta.1+abc1234.zip.sha256') -split '\\s+'; (Get-FileHash \$file).Hash -eq \$hash
\$hash, \$file = (Get-Content 'NetBSD-1.1.0-beta.1+abc1234.wsl.sha256') -split '\\s+'; (Get-FileHash \$file).Hash -eq \$hash
\`\`\`

</details>" "$(sh "$notes" v1.1.0-beta.1 "$repo" $(sha256 1.1.0-beta.1+abc1234))"

check "lists the first release's commits" "## What's changed

<details>
<summary>🧰 Other changes (1)</summary>

- Add the project $(link "$first")

</details>

**Full changelog:** [all commits]($repo/commits/v1.0.0)" "$(sh "$notes" v1.0.0 "$repo")"

chore=$(commit 'chore: tidy')
git tag -a v1.1.0 -m v1.1.0
out=$(sh "$notes" v1.1.0 "$repo")
check "starts a final release with its changes" "## What's changed" "$(printf '%s\n' "$out" | head -n 1)"
check "lists a final release's commits since the previous final release" \
	"- **vmctl:** Add a thing $(link "$feat")" "$(printf '%s\n' "$out" | grep -F 'Add a thing')"
check "compares a final release with the previous final release" \
	"**Full changelog:** [v1.0.0...v1.1.0]($repo/compare/v1.0.0...v1.1.0)" "$(printf '%s\n' "$out" | tail -n 1)"
check "counts a final release's other changes" "<summary>🧰 Other changes (4)</summary>" \
	"$(printf '%s\n' "$out" | grep -F 'Other changes')"
check "shows other changes with their whole subject" "- chore: tidy $(link "$chore")" \
	"$(printf '%s\n' "$out" | grep -F 'tidy (')"
check "leaves out reverted commits" "" "$(printf '%s\n' "$out" | grep -F 'add something')"
check "leaves out merges" "" "$(printf '%s\n' "$out" | grep -F 'Merge')"

commit 'ci: cache the downloads' > /dev/null
commit 'test: cover the notes' > /dev/null
# A lightweight tag has no message of its own.
git tag v1.1.1
check "says when nothing changed for users" "## What's changed

No user-facing changes.

<details>
<summary>🧰 Other changes (2)</summary>" "$(sh "$notes" v1.1.1 "$repo" | head -n 7)"

printf '# Project\n\n## Usage\n' > README.md
kept=$(commit 'feat: add the original')
commit 'revert: feat: add the original' "This reverts commit $kept." > /dev/null
undo=$(git rev-parse HEAD)
commit 'revert: revert: feat: add the original' "This reverts commit $undo." > /dev/null
git tag -a v1.2.0-rc.1 -m v1.2.0-rc.1
# shellcheck disable=SC2046 # one argument per file
out=$(sh "$notes" v1.2.0-rc.1 "$repo" $(sha256 1.2.0-rc.1+abc1234))
check "keeps a commit whose revert was reverted" "### ✨ Features

- Add the original $(link "$kept")

**Full changelog:** [v1.1.1...v1.2.0-rc.1]($repo/compare/v1.1.1...v1.2.0-rc.1)" \
	"$(printf '%s\n' "$out" | sed -n '/^### /,/^\*\*Full/p')"
check "links the README when it has no install heading" \
	"For how to install it, see the [README]($repo/blob/v1.2.0-rc.1/README.md)." \
	"$(printf '%s\n' "$out" | grep -F 'For how to install')"
check "leaves out the message of a tag with one line" "## Download" "$(printf '%s\n' "$out" | sed -n 4p)"

echo "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  NetBSD.tar.gz" > other.sha256
check "refuses a file of an unknown kind" "error: NetBSD.tar.gz matches no kind of file in release-notes.sh" \
	"$(sh "$notes" v1.2.0-rc.1 "$repo" other.sha256 2>&1 >/dev/null)"

exit "$failed"
