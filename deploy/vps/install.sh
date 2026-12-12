#!/usr/bin/env bash
# Install AI Job Search on a Linux VPS (Ubuntu/Debian tested) for unattended runs.
# Runs as your normal user: no sudo needed. Safe to re-run.
#
#   bash deploy/vps/install.sh                # tools + portals + scheduled timer
#   bash deploy/vps/install.sh --with-latex   # also install TinyTeX for /apply PDFs
#   bash deploy/vps/install.sh --no-timer     # skip the systemd timer
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WITH_LATEX=0
WITH_TIMER=1
for arg in "$@"; do
  case "$arg" in
    --with-latex) WITH_LATEX=1 ;;
    --no-timer) WITH_TIMER=0 ;;
    -h|--help) sed -n 2,8p "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

say() { printf '\n==> %s\n' "$*"; }
export PATH="$HOME/.local/bin:$HOME/.bun/bin:$PATH"

say "Checking prerequisites"
missing=0
for cmd in git python3 flock; do
  command -v "$cmd" >/dev/null || { echo "missing: $cmd"; missing=1; }
done
if ! command -v claude >/dev/null; then
  echo "missing: claude. Install it with: curl -fsSL https://claude.ai/install.sh | bash"
  missing=1
fi
python3 -m venv --help >/dev/null 2>&1 || { echo "missing: python3-venv (sudo apt install python3-venv)"; missing=1; }
[ "$missing" -eq 0 ] || exit 1
command -v bun >/dev/null || echo "note: bun not found. Portal CLIs need it (curl -fsSL https://bun.sh/install | bash); /scrape falls back to WebSearch without it."
claude --version

say "Python venv with pypdf (.venv)"
python3 -m venv "$REPO/.venv"
"$REPO/.venv/bin/pip" install --quiet --upgrade pip pypdf
"$REPO/.venv/bin/python" -c "import pypdf; print('pypdf', pypdf.__version__)"

say "Portal CLIs in .agents/skills (none installed is fine)"
if command -v bun >/dev/null; then
  (cd "$REPO" && "$REPO/.venv/bin/python" tools/install_portal_clis.py)
fi

if [ "$WITH_LATEX" -eq 1 ]; then
  say "TinyTeX (user install in ~/.TinyTeX)"
  if ! ls -d "$HOME"/.TinyTeX/bin/* >/dev/null 2>&1; then
    tmp="$(mktemp -d)"
    curl -fsSL https://yihui.org/tinytex/install-bin-unix.sh -o "$tmp/install.sh"
    sh "$tmp/install.sh" "" --no-path
    rm -rf "$tmp"
  fi
  TINYTEX_BIN="$(ls -d "$HOME"/.TinyTeX/bin/* | head -n 1)"
  "$TINYTEX_BIN/tlmgr" install \
    moderncv fontawesome5 fontawesome6 academicons import luatexbase pgf \
    titlesec textpos xltxtra xunicode cite realscripts needspace setspace
  grep -qs "$TINYTEX_BIN" "$HOME/.bashrc" || echo "export PATH=\"$TINYTEX_BIN:\$PATH\"" >> "$HOME/.bashrc"
  command -v fc-list >/dev/null || echo "note: xelatex needs fontconfig (sudo apt install fontconfig)"
  (cd "$REPO/cv" && "$TINYTEX_BIN/lualatex" -interaction=nonstopmode -halt-on-error main_example.tex >/dev/null && echo "CV smoke test compiled")
fi

mkdir -p "$REPO/runs"
chmod +x "$REPO/deploy/vps/run-search.sh"

if [ "$WITH_TIMER" -eq 1 ]; then
  say "systemd user timer"
  unit_dir="$HOME/.config/systemd/user"
  mkdir -p "$unit_dir"
  sed "s#@REPO@#$REPO#g; s#@HOME@#$HOME#g" "$REPO/deploy/vps/systemd/ai-job-search.service" > "$unit_dir/ai-job-search.service"
  if [ ! -f "$unit_dir/ai-job-search.timer" ]; then
    cp "$REPO/deploy/vps/systemd/ai-job-search.timer" "$unit_dir/ai-job-search.timer"
  else
    echo "keeping your existing ai-job-search.timer (schedule edits are preserved)"
  fi
  systemctl --user daemon-reload
  systemctl --user enable --now ai-job-search.timer
  if [ "$(loginctl show-user "$USER" -p Linger --value 2>/dev/null)" != "yes" ]; then
    echo "note: run 'sudo loginctl enable-linger $USER' so the timer fires while you are logged out"
  fi
  systemctl --user list-timers ai-job-search.timer --no-pager
fi

say "Done"
cat <<MSG
Next steps:
  1. Make sure Claude Code is signed in on this box: claude auth status
  2. Fill in your profile: cd $REPO && claude, accept the folder trust prompt, then run /setup
  3. Try a run now: $REPO/deploy/vps/run-search.sh
  Results land in $REPO/runs/ (latest.md is the newest). Logs: journalctl --user -u ai-job-search
MSG
