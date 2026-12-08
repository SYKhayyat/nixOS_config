# ShaulOS — common tasks. Run `just` (or `just --list`) to see everything.
host := "desktop"

# List available recipes
default:
    @just --list

# ── One rule, and it is the only reason `--no-update-lock-file` is below ──
#
# Nothing in this file may change flake.lock except `just lock`.
#
# Without the flag, nix resolves an input the lock does not pin, writes the
# entry and carries on — so you switch to a system built from inputs that are
# not the ones you committed, and nothing prints. That is not hypothetical:
# flake.nix declared six inputs and flake.lock pinned four for fourteen entries,
# and the only thing that knew was a line in CHANGES.md.
#
# nixos-rebuild does not parse this flag itself; it forwards what it does not
# recognise to `nix build`.
#
# The other things these recipes may touch are the OmniRush pins in
# packages/omnirush*.nix and the blocklist pins in packages/blocklists.nix, and
# that is deliberate — see `_omnirush-bump` and `_blocklist-bump` below for why
# the refresh lives here and not in the flake.

# Rebuild and switch the running system
switch: _omnirush-bump _blocklist-bump
    sudo nixos-rebuild switch --flake .#{{host}} --no-update-lock-file

# Activate without adding a bootloader entry (safe to try things)
test: _omnirush-bump _blocklist-bump
    sudo nixos-rebuild test --flake .#{{host}} --no-update-lock-file

# Build only — no activation
build: _omnirush-bump _blocklist-bump
    nixos-rebuild build --flake .#{{host}} --no-update-lock-file

# The compositors are NOT here — they are greeter sessions, pick them at login.

# Show which specialisations exist for next boot (`study` and `focus`)
specialisations:
    @ls /run/current-system/specialisation 2>/dev/null || echo "none active"

# Update every flake input and show the diff
update:
    nix flake update

# `--no-update-lock-file` here too: `nix fmt` resolves the flake to find the
# formatter, so without it this recipe was the one hole in the rule stated at
# the top of this file — a command nobody thinks of as touching the lock, which
# is precisely the kind that does.
#
# NOTE on the one-line comments below: `just --list` is the default recipe, so
# it is what you see every time you type `just`, and it uses only the LAST
# contiguous comment block above a recipe. A blank line therefore separates the
# reasoning from the summary — without it, `--list` prints the closing sentence
# of an essay as the description, which is how this file used to advertise
# `check` as "carries on, which is how flake.lock came to account for four of
# six."

# Format all .nix files (RFC style)
fmt:
    nix fmt --no-update-lock-file

# `--no-update-lock-file` is the part that makes this honest — without it nix
# quietly resolves an input the lock does not pin and carries on, which is how
# flake.lock came to account for four of six.
#
# This is the SLOW one: `nix flake check` runs all four checks, and the fourth
# is the closure build. Reach for `just lint` or `just eval` first.

# Everything CI checks (statix, deadnix, the closure) — slow, ~40m
check:
    nix flake check --no-update-lock-file --print-build-logs

# This exists because README.md's CI table used to offer `just check` as the
# by-hand equivalent of CI's `lint` job, and `just check` is `nix flake check`:
# all four checks, including the closure build. The table was telling you a
# 40-minute command was a 2-minute one. Now the row is true.

# statix + deadnix + the docs check — CI's `lint` job, ~2m
lint:
    nix build --no-link --print-build-logs --no-update-lock-file \
        .#checks.x86_64-linux.statix \
        .#checks.x86_64-linux.deadnix \
        .#checks.x86_64-linux.docs

# All three of the things CI's `eval` job proves, not one.
#
# Step 1 forces the entire module system: every option type, every `pkgs.<name>`,
# both compositors, plasma-manager, and `study` (an inheriting specialisation is
# reachable from `system.build.toplevel` via its `children`). Minutes, not tens
# of minutes, and it is what catches the class of bug this config has actually
# shipped.
#
# Steps 2 and 3 are here because step 1 alone is not what the README said it
# was, and that was proven by construction: deleting the entire
# `specialisation.focus` block from hosts/desktop/configuration.nix left step 1
# **green** — it emitted a drvPath and noticed nothing — while CI went red. The
# config could silently lose a whole specialisation and the documented local
# gate passed.
#
# Step 3 is the one that is not belt-and-braces either. `focus` is built with
# `inheritParentConfig = false`, so it is a separate module-system evaluation
# with its own import list; forcing the parent's toplevel forces `study`'s but
# says nothing about a broken import inside `focus`.

# The fast gate: force the whole module system + both specialisations, build nothing
eval:
    @nix eval --raw --no-update-lock-file .#nixosConfigurations.{{host}}.config.system.build.toplevel.drvPath
    @echo
    @echo "── the specialisations are the ones we think ──"
    @got=$(nix eval --json --no-update-lock-file .#nixosConfigurations.{{host}}.config.specialisation --apply builtins.attrNames); \
        echo "specialisations: $got"; \
        test "$got" = '["focus","study"]' || { \
            echo 'FAIL: expected exactly ["focus","study"] — see README, "The two specialisations"'; \
            exit 1; \
        }
    @echo "── the focus specialisation evaluates ──"
    @nix eval --raw --no-update-lock-file .#nixosConfigurations.{{host}}.config.specialisation.focus.configuration.system.build.toplevel.drvPath
    @echo

# Build the closure, then ask it whether it is the machine README.md describes:
# no browser is a system package in any closure, `study` has none of them at
# all and its radios are genuinely off, and neither specialisation generates a
# `dhcpcd.service`.

# Build the closure and assert what it claims about itself — slow, ~40m
closure:
    nix build --print-build-logs --no-update-lock-file .#checks.x86_64-linux.toplevel
    bash tools/check-closure.sh ./result

# What you run after adding an input to flake.nix. Nothing else will do it for
# you any more, on purpose — see the rule at the top of this file.

# Re-lock the inputs without changing their versions
lock:
    nix flake lock
    @git diff --stat flake.lock

# opencode and freebuff are the two packages on this machine that are not from
# nixpkgs: both come from the numtide `llm-agents` input, which tracks the
# upstream releases rather than a stable branch — see the note beside
# `llm-agents.opencode2` in modules/home/toolkit.nix. Nothing else moves when
# the agents do, so this is the narrow half of `just update`.

# Bump opencode and freebuff to the newest upstream releases
update-opencode:
    nix flake update llm-agents
    @git diff --stat flake.lock

# Emacs is the fourth input that is not nixpkgs, and the same shape of narrow
# bump: `github:SYKhayyat/emacs-configs` is pinned, and the store copy is
# read-only, so a change to the configuration reaches this machine by moving the
# pin and rebuilding. (Editing `~/emacs-configs` changes nothing until it is
# pushed — see docs/ONBOARDING.md §6.)
update-emacs:
    nix flake update emacsConfigs
    @git diff --stat flake.lock

# OmniRush is the third non-nixpkgs package, and the only one whose update is
# not a `nix flake update` away: both of its halves are local derivations
# carrying a hand-pinned version, URL and SRI hash, so a bump is six edits.
# Upstream releases faster than that can be done by hand — the GUI went
# 3.3.3 → 3.4.1 in two days — and past its deadline the gateway answers model
# requests with HTTP 426, so falling behind is not a slow drift but a stop.
#
# The hashes are read, never computed: npm's `dist.integrity` is the digest Nix
# checks, and the GUI publishes a SHA256SUMS.txt. See tools/bump-omnirush.py.
#
# The two halves version independently (app 3.x on GitHub, CLI 2.x on npm), so
# `--version` would pin both to the same number; `just update-omnirush` sends
# each to its own `latest` instead, which is almost always what is wanted.
#
# And every rebuild moves them, which is the whole point of the next recipe.

# ── Why "latest on rebuild" is a recipe and not a line in flake.nix ─────────
#
# The request is "every time I rebuild I should get the latest one", and in a
# pure flake that cannot be written down. Naming a moving target at eval time
# needs the content's hash before you have the content:
#
#   $ nix eval .#v        # v = builtins.fetchurl { url = ".../omnirush/latest"; }
#   error: in pure evaluation mode, 'fetchurl' requires a 'sha256' argument
#
# Two ways around it, both worse than the command they replace:
#
#   --impure     every recipe that reads the flake needs the flag, forever,
#                including CI, and the pin stops being a fact in the tree.
#   IFD          a curl derivation read during eval. Every `nix eval` becomes a
#                network fetch, `--offline` and the study airgap stop working,
#                and a hash cannot be checked against anything.
#
# What the pin buys is the thing worth having: when upstream ships a broken
# release or renames the bundle layout again (3.2.x → 3.3.x moved /opt), the
# build fails and reverting one line un-breaks it. Taking that away to save one
# command is a bad trade. So the pin stays, and the recipe that rebuilds is the
# recipe that moves it — the version still lands in git, still shows in
# `git diff`, and `nixos-rebuild rollback` still returns to a known-good build.
#
# A failed bump warns and carries on instead of aborting, because the two
# causes want opposite answers: a dead network is exactly when you most need to
# rebuild, and an upstream release that no longer resolves is what
# `update-omnirush --version` is for.

# Private: a dependency of switch/build/test, not something to type
_omnirush-bump:
    @python3 tools/bump-omnirush.py || echo "warning: could not bump omnirush — this build is stale by however far upstream moved. See 'just update-omnirush'."

# Bump the OmniRush CLI and desktop app to their newest upstream releases
update-omnirush:
    python3 tools/bump-omnirush.py
    @git diff --stat packages/omnirush.nix packages/omnirush-gui.nix

# Show what a bump would do without writing, for when latest looks wrong
omnirush-check:
    python3 tools/bump-omnirush.py --check

# ── The blocklists, which age by the hour ─────────────────────────────────
#
# packages/blocklists.nix pins three Hagezi lists by content hash, and upstream
# rebuilds them several times a day. Same rule as the OmniRush pins and the
# same reason: a pure flake cannot name a moving target at eval time, so the
# recipe that rebuilds is the recipe that moves the pin.
#
# The difference is what a stale pin costs. A stale OmniRush pin breaks at a
# deadline; a stale blocklist pin just blocks yesterday's domains — the adult
# sites do not move, the malware ones do. So the warning this bump prints when
# it cannot reach the network is worth ignoring, and the pin is worth reading
# when something you did not expect stops resolving.
#
# The lists are ~15 MB of download per rebuild. If that ever matters, the honest
# answer is `just switch` without the bump (it is a normal `nixos-rebuild` line
# inside the recipe) rather than dropping the refresh.

# Private: a dependency of switch/build/test, not something to type
_blocklist-bump:
    @python3 tools/bump-blocklists.py || echo "warning: could not bump the blocklists — this build blocks the domains from the last successful bump. See 'just update-blocklists'."

# Move the adult and malware blocklist pins to upstream's current contents
update-blocklists:
    python3 tools/bump-blocklists.py
    @git diff --stat packages/blocklists.nix

# Show what a blocklist bump would do without writing
blocklists-check:
    python3 tools/bump-blocklists.py --check

# The version in the comment beside `llm-agents.opencode2` goes stale the day
# after it is written, and there is no other way to see what you are running
# without switching to find out. So: what the lock installs, then upstream's
# newest tag — two lines that answer the only question this file gets asked
# about opencode.
#
# Two details are load-bearing. `sst/opencode` is now a redirect to
# `anomalyco/opencode`, so a bare `curl -s` to the old name prints a
# rate-limit-looking body that greps to nothing. And the body is read into a
# variable before it is grepped: `curl … | grep -m1` answers correctly, but
# grep exits on the first match and takes curl's stdout with it, so curl exits
# 23 and prints "Failure writing output to destination" over the answer.
# Nothing inside a recipe body can be a comment — just echoes those lines
# before running them — which is why this note is up here.

# Show the locked vs upstream-newest opencode version
opencode-version:
    @nix eval --raw --no-update-lock-file \
        .#nixosConfigurations.{{host}}._module.args.pkgs.llm-agents.opencode2.version
    @echo
    @json=$(curl -fsSL https://api.github.com/repos/anomalyco/opencode/releases/latest) && \
        echo "$json" | grep -m1 '"tag_name"'

# Idempotent: it checks for files, not directories, and skips what it finds.
# A timer also runs this 2 minutes after boot — this is for when you've just
# finished `rclone config`, or a fetch failed and you fixed the reason.

# Fetch ~/Documents from Google Drive + GitHub if it isn't there yet
bootstrap-data:
    sudo systemctl start shaulos-data-bootstrap.service
    @journalctl -u shaulos-data-bootstrap.service -n 30 --no-pager

# Garbage-collect generations older than 14 days
gc:
    sudo nix-collect-garbage --delete-older-than 14d
    nix-collect-garbage --delete-older-than 14d

# Delete all old generations and keep only the current one (same as ~/clean)
clean:
    sudo nix-collect-garbage -d
    sudo /run/current-system/bin/switch-to-configuration boot

# Regenerate combined.txt (a single-file dump of all sources, e.g. to paste)
bundle:
    find . -name '*.nix' -not -path './.git/*' -exec sh -c 'echo "===== $1 ====="; cat "$1"; echo' _ {} \; > combined.txt
