#!/bin/zsh
# Makes the public repository's first commit in a folder outside this
# repository. It copies what may be published, checks the copy for anything
# that must not be (personal identifiers, home network details, secrets) and,
# when every check passes, makes the copy a git repository with one commit and
# the submodule pinned as it is here. It pushes nothing.
#
# Vision Captain goes public as a new repository started from this copy, not
# by making the private one public: its history and branches hold drafts, logs
# and identifiers that were deleted later (decided 26 November 2026).
#
# Only tracked files are copied, from the commit checked out, and only the
# paths named in `allowed` below. A new top-level file or folder stays private
# until it is added there.
#
# Usage: scripts/export-public.zsh [folder for the copy]
# Exit status 0 only when every check passes and the repository was made.
#
# The folder must not exist, or must be one an earlier run of this script
# made: the script leaves a marker file in it, and removes nothing without one.
set -e
setopt pipefail
cd "${0:A:h}/.."
out=${1:-$HOME/Library/Caches/vision-captain-public-export}
out=${out:A}
marker=.vision-captain-public-export

# What is published. Everything else stays in the private repository:
# release-assets, results, the App Store Connect and release scripts, the
# private patterns this script reads, and the plans, review notes, outreach
# and test logs under docs.
allowed=(
  .gitignore
  .gitmodules
  .gitleaks.toml
  README.md
  LICENSE
  LICENSING.md
  CONTRIBUTING.md
  SECURITY.md
  Config
  Core
  MacApp
  SharedUI
  VisionApp
  VisionHDMI.xcodeproj
  RemotePlay
  catalogue
  scripts/verify.sh
  scripts/sync-catalogue.sh
  scripts/export-public.zsh
  docs/third-party.md
  docs/measurements.md
  docs/images
  docs/licences
  docs/visionos-capture-capabilities.md
  tools/hardware-doctor
  tools/sdk-probes
  tools/vt-encode-bench
)
# Files the public repository must have, whether or not they exist here yet.
required=(LICENSE LICENSING.md README.md CONTRIBUTING.md SECURITY.md docs/third-party.md docs/measurements.md)

# Checks and exceptions that name private things (the developer team, the
# consoles' names, the author's name, the home router, the support address)
# are kept in a file that is not published, so this script does not publish
# what it looks for. That file adds to the two arrays below.
#
# private_checks: three words each: what it is, the pattern, "fail" or "warn".
# exceptions: four words each: the check's name exactly, the file, the one
#   value allowed in that file, and the reason. A line is let through only when
#   it is in that file and stops matching once that value is taken out of it.
#   Keep them narrow: one file and one value each, never a folder or a range.
private_checks=()
exceptions=(
  "The Apple developer team" Config/Local.example.xcconfig "DEVELOPMENT_TEAM = ABCDE12345"
  "A made-up team in the example a developer copies. It is nobody's identifier."
)
private=scripts/export-private.zsh
[[ -e $private ]] && source $private

present=()
for item in $allowed; do
  if [[ -n "$(git ls-files -- $item | head -1)" ]]; then present+=($item); fi
done

case $out in
  ${PWD}|${PWD}/*) print -u2 "The copy must be outside the repository: $out"; exit 2 ;;
esac
if [[ -e $out || -L $out ]]; then
  if [[ ! -d $out || -L $out || ! -f $out/$marker ]]; then
    print -u2 "$out exists and this script did not make it (it has no $marker file)."
    print -u2 "Nothing was removed. Name a folder that does not exist yet, or remove that one yourself."
    exit 2
  fi
  rm -rf -- "${out:?}"
fi
mkdir -p $out
print "Made by scripts/export-public.zsh, which may remove this folder and make it again." > $out/$marker
git archive HEAD -- $present | tar -x -C $out
commit=$(git rev-parse --short HEAD)
files=$(find $out -type f ! -name $marker | wc -l | tr -d ' ')
print "Copied $files files from $commit to $out"

failures=0
warnings=0

# Prints the files of the copy in which a pattern is found, with a count each.
# $1 says what it is, $2 is the pattern, $3 is "fail" or "warn", and $4, if
# given, is a pattern for lines that are never a finding (Swift attributes
# that look like addresses, and such). Lines covered by `exceptions` are let
# through and listed at the end, so each one is seen on every run.
excused=()
check() {
  local what=$1 pattern=$2 kind=$3 allow=${4:-}
  local lines line file text rest found="" i
  # This script names what it looks for, so it is left out of its own search.
  lines=$(cd $out && grep -rIEn --exclude=export-public.zsh --exclude=$marker -- $pattern . 2>/dev/null || true)
  if [[ -n $allow && -n $lines ]]; then
    lines=$(print -r -- $lines | grep -vE -- $allow || true)
  fi
  [[ -z $lines ]] && return 0
  for line in ${(f)lines}; do
    file=${${line%%:*}#./}
    text=${line#*:*:}
    for (( i = 1; i <= $#exceptions; i += 4 )); do
      if [[ $exceptions[i] == $what && $exceptions[i+1] == $file ]]; then
        rest=${text//${(b)exceptions[i+2]}/}
        if [[ $rest != $text ]] && ! print -r -- $rest | grep -qE -- $pattern; then
          excused+=("$what: $file: $exceptions[i+2]")
          continue 2
        fi
      fi
    done
    found+="$file"$'\n'
  done
  [[ -z $found ]] && return 0
  found=$(print -rn -- $found | sort | uniq -c | sort -rn)
  local count=$(print -r -- $found | wc -l | tr -d ' ')
  if [[ $kind == fail ]]; then
    failures=$((failures + 1))
    print "\nFAIL  $what: $count files"
  else
    warnings=$((warnings + 1))
    print "\nwarn  $what: $count files"
  fi
  print -r -- $found | head -12 | sed 's/^/      /'
  (( count > 12 )) && print "      and $((count - 12)) more"
  return 0
}

print "\n== People, devices and the home network"
check "A device's own identifier" '0000[0-9A-F]{4}-[0-9A-F]{16}' fail
check "The Apple developer team" 'DEVELOPMENT_TEAM = [A-Z0-9]{10}' fail
# Not addresses: Swift and Doxygen attributes, image scales, linker paths, and
# the example and no-reply domains, which are nobody's.
check "An email address" '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z0-9.-]*[A-Za-z]{2,}' fail '@(example\.(com|org|net)|noreply\.|users\.noreply\.|2x|3x)|@(MainActor|Observable|Test|Suite|State|Environment|Bindable|Entry|escaping|Sendable|unchecked|discardableResult|objc|available|preconcurrency|testable|ViewBuilder|AppStorage|Namespace|main|inlinable|autoclosure|convention|retroactive|isolated|ObservationIgnored|Published|frozen|unknown|param|return|brief|file|tparam|retval|see|note|class|interface|end|property|implementation|import|ref|rpath|executable_path|loader_path)'
# Private ranges. The ranges kept for documentation (192.0.2.0/24,
# 198.51.100.0/24, 203.0.113.0/24) are nobody's and are what tests should use.
check "A home network address" '(^|[^0-9.])(192\.168|10\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01]))\.[0-9]+\.[0-9]+' fail
check "A path on a person's Mac" '/Users/[a-z]+/' fail '/Users/(you|me|name|example)/'
if (( $#private_checks )); then
  for (( n = 1; n <= $#private_checks; n += 3 )); do
    check $private_checks[n] $private_checks[n+1] $private_checks[n+2]
  done
else
  failures=$((failures + 1))
  print "\nFAIL  $private is missing, so the developer team, the consoles' names, the author's name and the home router were not looked for"
fi

print "\n== Secrets"
check "A private key" 'BEGIN (RSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY' fail
check "An App Store Connect key" 'AuthKey_[A-Z0-9]{8,}|ASC_(KEY|ISSUER)[A-Z_]*=[^$" ]' fail
check "A token" 'gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|eyJ[A-Za-z0-9_-]{20,}\.eyJ[A-Za-z0-9_-]{20,}' fail
if command -v gitleaks >/dev/null; then
  if ! gitleaks detect --no-git --source $out --config .gitleaks.toml --redact --no-banner > $out.gitleaks.txt 2>&1; then
    failures=$((failures + 1))
    print "\nFAIL  gitleaks found something: see $out.gitleaks.txt"
  fi
else
  warnings=$((warnings + 1))
  print "\nwarn  gitleaks is not installed, so only the patterns above were looked for (brew install gitleaks)"
fi

print "\n== What a public repository needs"
for file in $required; do
  if [[ ! -e $out/$file ]]; then
    failures=$((failures + 1))
    print "FAIL  missing: $file"
  fi
done
if [[ -e $out/LICENSE ]] && ! grep -q 'GNU AFFERO GENERAL PUBLIC LICENSE' $out/LICENSE; then
  failures=$((failures + 1))
  print "FAIL  LICENSE is not the GNU Affero General Public License, which linking chiaki-ng's core requires"
fi

print "\n== Large files, to be sure each belongs"
large=$(cd $out && find . -type f -size +1000k -exec ls -l {} \; | awk '{printf "      %.1f MB  %s\n", $5 / 1048576, $9}' | sort -rn)
[[ -n $large ]] && print -r -- $large || print "      none over 1 MB"

if (( $#excused )); then
  print "\n== Let through by a written exception"
  print -l -- ${(u)excused} | sed 's/^/      /'
fi

print "\n$failures checks failed, $warnings warnings."
if (( failures > 0 )); then
  print "Not ready to publish, and no repository was made. The copy is at $out for looking at; it is remade each run."
  exit 1
fi

# The copy becomes the new repository: one commit, with each submodule added
# from the address in .gitmodules and checked out at exactly the commit this
# repository's own index pins. A clone of the result then has it pinned too,
# and RemotePlay/build.zsh has the git checkout it needs.
print "\n== The new repository"
identity=(-c user.name="Vision Captain" -c user.email="noreply@chendoom.co.uk" -c commit.gpgsign=false)
submodules=()
git ls-tree -r HEAD | awk '$2 == "commit" { print $3, $4 }' | while read -r pin sub; do
  [[ -n $pin && -n $sub ]] || continue
  # Only those inside what is published.
  [[ -n ${present[(r)${sub%%/*}]} ]] && submodules+=($pin $sub)
done
git -C $out init --quiet --initial-branch=main
print -r -- /$marker >> $out/.git/info/exclude
git -C $out add --all
for pin sub in $submodules; do
  url=$(git config --file .gitmodules --get submodule.$sub.url) \
    || { print -u2 "No address in .gitmodules for the submodule $sub"; exit 1 }
  # git archive leaves an empty folder where the submodule is.
  [[ -d $out/$sub ]] && rmdir -- "${out:?}/${sub:?}"
  git -C $out submodule --quiet add $url $sub
  git -C $out/$sub checkout --quiet --detach $pin
  git -C $out add $sub
  print "      $sub at $pin, from $url"
done
git -C $out $identity commit --quiet -m "Vision Captain's source"
for pin sub in $submodules; do
  made=$(git -C $out ls-tree HEAD $sub | awk '{ print $3 }')
  if [[ $made != $pin ]]; then
    print -u2 "The new repository pins $sub at ${made:-nothing}, not $pin"; exit 1
  fi
done
if [[ -n "$(git -C $out status --porcelain)" ]]; then
  print -u2 "The new repository has files left out of its commit:"; git -C $out status --short >&2; exit 1
fi
print "      one commit, $(git -C $out rev-parse --short HEAD), on main"
print "\nEvery check passed. $out is the new repository: clone it, or add a remote and push."
