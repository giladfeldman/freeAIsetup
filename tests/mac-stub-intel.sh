#!/bin/bash
# Exercises the Intel-Mac branch of setup-mac.sh (no Homebrew: each tool from its maker) on Linux with small
# fakes that record how they were called. Proves the control flow, not that the real installers work.
# the OpenCode versions the cases use come from the setup itself (OPENCODE_PIN = installed, OPENCODE_MIN = the oldest
# kept), so a re-pin needs no edit here
[ -e /etc/metascience-test-image ] || { echo "Refused: this test installs and deletes in the home folder. Run it only in the Docker test image (tests/run-tests.ps1)."; exit 2; }
OCV="$(sed -n 's/^OPENCODE_PIN="\([0-9.]*\)".*/\1/p' "$(dirname "$0")/../setup-mac.sh" | head -1)"; [ -n "$OCV" ] || { echo "MISS no OPENCODE_PIN in setup-mac.sh"; exit 1; }
OCM="$(sed -n 's/^OPENCODE_MIN="\([0-9.]*\)".*/\1/p' "$(dirname "$0")/../setup-mac.sh" | head -1)"; [ -n "$OCM" ] || { echo "MISS no OPENCODE_MIN in setup-mac.sh"; exit 1; }
OCV_RX="${OCV//./\\.}"; OCM_RX="${OCM//./\\.}"
set -u
export MS_LOG_ENV=local   # test runs never count as real installs or send real alerts
STUB=/tmp/stubs; mkdir -p "$STUB"; CALLS=/tmp/calls.log; : > "$CALLS"
mk() { printf '#!/bin/bash\necho "%s $*" >> %s\n%s\n' "$1" "$CALLS" "${2:-exit 0}" > "$STUB/$1"; chmod +x "$STUB/$1"; }
# a real Node tarball with a fake node inside, and its checksum, as nodejs.org would serve them
NT=/tmp/nodetar; mkdir -p "$NT/node-v22.9.9-darwin-x64/bin"
printf '#!/bin/bash\necho v22.9.9\n' > "$NT/node-v22.9.9-darwin-x64/bin/node"; chmod +x "$NT/node-v22.9.9-darwin-x64/bin/node"
tar -czf "$NT/node-v22.9.9-darwin-x64.tar.gz" -C "$NT" node-v22.9.9-darwin-x64
NSUM="$(sha256sum "$NT/node-v22.9.9-darwin-x64.tar.gz" | cut -d' ' -f1)"
# a stand-in for VS Code's code command: keeps a list of add-ons with versions, as the real add-on store gave them on
# 2026-11-16 (the Python add-on brings two more, the R add-on one); FAKE_CODE_OLD = a VS Code too old for the newest
cat > /tmp/code-fake <<'CODE'
#!/bin/bash
echo "code $*" >> /tmp/calls.log
L=/tmp/codelist; touch "$L"
case " $* " in *" --version "*) printf '1.139.1\nabc\narm64\n'; exit 0 ;; esac
case " $* " in *" --help "*) printf 'Visual Studio Code 1.139.1\n\nUsage: code [options][paths...]\n'; exit 0 ;; esac
case " $* " in *" --list-extensions "*) case " $* " in *" --show-versions "*) cat "$L" ;; *) cut -d@ -f1 "$L" ;; esac; exit 0 ;; esac
force=0; for a in "$@"; do [ "$a" = --force ] && force=1; done
prev=""; for a in "$@"; do
  if [ "$prev" = --install-extension ]; then
    if grep -q "^$a@" "$L" && [ "$force" = 0 ]; then echo "Extension '$a' is already installed."
    else
      case "$a" in ms-python.python) v=2026.10.0; [ -n "${FAKE_CODE_OLD:-}" ] && v=2025.2.0 ;; reditorsupport.r) v=3.4.0; [ -n "${FAKE_CODE_OLD:-}" ] && v=2.8.8 ;; *) v=1.0.0 ;; esac
      grep -v "^$a@" "$L" > "$L.t"; mv "$L.t" "$L"; echo "$a@$v" >> "$L"
      case "$a" in ms-python.python) w="ms-python.vscode-pylance@2026.4.1 ms-python.debugpy@2026.6.0" ;; reditorsupport.r) w="reditorsupport.r-syntax@0.1.5" ;; *) w="" ;; esac
      for c in $w; do grep -q "^${c%@*}@" "$L" || echo "$c" >> "$L"; done
    fi
  fi; prev="$a"; done; exit 0
CODE
chmod +x /tmp/code-fake; rm -f /tmp/codelist
mk uname 'case "$1" in -s) echo Darwin;; -m) echo x86_64;; *) echo Darwin;; esac'
mk sw_vers 'echo 15.8.2'
mk sudo 'if [ "$1" = -v ] || [ "$1" = -n ]; then exit 0; fi; "$@"'
mk brew 'exit 1'
mk xcode-select '[ -f /tmp/clt-installed ] && { echo /Library/Developer/CommandLineTools; exit 0; }; exit 2'
mk softwareupdate 'case "$1" in -l) echo "   * Label: Command Line Tools for Xcode-16.4";; -i) touch /tmp/clt-installed;; esac; exit 0'
mk installer 'case "$2" in *R-*) printf "#!/bin/bash\necho \"R version 4.6.2 (2026-10-31)\"\n" > '"$STUB"'/R; cp '"$STUB"'/R '"$STUB"'/Rscript; chmod +x '"$STUB"'/R '"$STUB"'/Rscript;; *quarto*) printf "#!/bin/bash\necho 1.8.25\n" > '"$STUB"'/quarto; chmod +x '"$STUB"'/quarto;; esac; exit 0'
mk hdiutil 'if [ "$1" = attach ]; then mkdir -p "$5/RStudio.app"; fi; exit 0'
mk ditto 'mkdir -p "${@: -1}"; if [ "$1" = -x ]; then case "$3" in *vscode.zip) b="$4/Visual Studio Code.app/Contents/Resources/app/bin"; mkdir -p "$b"; cp /tmp/code-fake "$b/code";; esac; elif [ -d "$1" ]; then cp -R "$1/." "${@: -1}/"; fi; exit 0'
mk shasum 'sha256sum "$3"'
mk spctl 'echo "$4: accepted (stand-in)"; echo "source=Notarized Developer ID"; exit 0'   # a rejection stops the install: tests/gatekeeper.sh
mk open 'exit 0'
mk curl 'case " $* " in *" -w "*) echo 200; exit 0;; esac; url=""; out=""; prev=""; for a in "$@"; do case "$prev" in -o) out="$a";; esac; case "$a" in http*) url="$a";; esac; prev="$a"; done
case "$url" in
  *SHASUMS256.txt) echo "'"$NSUM"'  node-v22.9.9-darwin-x64.tar.gz"; exit 0;;
  */big-sur-x86_64/base/) echo "<a href=\"R-4.5.3-x86_64.pkg\">x</a> <a href=\"R-4.6.2-x86_64.pkg\">x</a> <a href=\"R-4.6.10-x86_64.pkg\">x</a>"; exit 0;;
  *astral.sh/uv/install.sh) printf "mkdir -p \$HOME/.local/bin; printf \"#!/bin/bash\\nexit 0\\n\" > \$HOME/.local/bin/uv; chmod +x \$HOME/.local/bin/uv\n"; exit 0;;
esac
[ -n "$out" ] || exit 0
case "$out" in
  *node-v22*) cp '"$NT"'/node-v22.9.9-darwin-x64.tar.gz "$out";;
  *.zip) (cd /tmp && rm -rf zz && mkdir zz && printf "#!/bin/bash\necho opencode v'"$OCV"'\n" > zz/opencode && chmod +x zz/opencode && python3 -c "import zipfile,sys;z=zipfile.ZipFile(sys.argv[1],\"w\");z.write(\"zz/opencode\",\"opencode\")" "$out");;
  *) : > "$out";;
esac; exit 0'
mk unzip 'python3 -c "import zipfile,sys,os;z=zipfile.ZipFile(sys.argv[1]);z.extractall(sys.argv[2]);[os.chmod(os.path.join(sys.argv[2],n),0o755) for n in z.namelist()]" "$3" "$5"'
mk df 'echo "Filesystem 1024-blocks Used Available"; echo "disk 1 1 52428800"'
for b in git node npm R Rscript quarto uv; do while p="$(command -v $b)"; do /usr/bin/sudo rm -f "$p" || break; done; done
export PATH="$STUB:$PATH" HOME=/tmp/fakehome; mkdir -p "$HOME"
export MS_TEST_OC_UNCHECKED=1   # the stand-in downloads cannot match the pinned OpenCode checksums (tests/opencode-sums.sh tests the check)
/usr/bin/sudo mkdir -p /Applications && /usr/bin/sudo chmod 777 /Applications
{ mkdir -p /tmp/student-setup && tar -C /src --exclude=./.claude/worktrees --exclude=./logs-worker/node_modules --exclude=./tmp -cf - . | tar -C /tmp/student-setup -xf -; } && cd /tmp/student-setup
bash setup-mac.sh --yes --skip-ai > /tmp/run.log 2>&1; rc=$?
echo "exit=$rc"; echo "--- log tail ---"; tail -15 /tmp/run.log; echo "--- calls ---"; grep -v '^uname\|^sw_vers\|^df' "$CALLS" | head -40
echo "--- step 2-3 output ---"; sed -n '/2\/9/,/4\/9/p' /tmp/run.log
pass=0; failn=0
t() { if grep -q "$2" "$CALLS"; then echo "PASS $1"; pass=$((pass+1)); else echo "MISS $1"; failn=$((failn+1)); fi; }
n() { if grep -q "$2" "$CALLS"; then echo "MISS $1"; failn=$((failn+1)); else echo "PASS $1"; pass=$((pass+1)); fi; }
o() { if grep -q "$2" /tmp/run.log; then echo "PASS $1"; pass=$((pass+1)); else echo "MISS $1"; failn=$((failn+1)); fi; }
n "Homebrew never asked to install"  "^brew install"
t "Apple tools via softwareupdate"   "^softwareupdate -i Command Line Tools for Xcode-16.4"
t "newest CRAN Intel R chosen"       "^installer -pkg .*R-4.6.10-x86_64.pkg -target /"
t "Quarto package installed"         "^installer -pkg .*quarto-1.8.25-macos.pkg"
t "RStudio disk image opened"        "^hdiutil attach"
t "RStudio copied to Applications"   "^ditto .*RStudio.app /Applications/RStudio.app"
t "Intel CLI downloaded"             "opencode-darwin-x64-baseline.zip"
t "Intel: VS Code from Microsoft"    "update.code.visualstudio.com/latest/darwin/stable"
t "Gatekeeper asked about the R package"     "^spctl --assess --type install -v .*R-4.6.10-x86_64.pkg"
t "Gatekeeper asked about the Quarto package" "^spctl --assess --type install -v .*quarto-1.8.25-macos.pkg"
t "Gatekeeper asked about RStudio"           "^spctl --assess --type execute -v .*/mnt/RStudio.app"
t "Gatekeeper asked about VS Code"           "^spctl --assess --type execute -v .*/x/Visual Studio Code.app"
o "an accepted verdict lets the install go ahead" "OK    R  "
n "Intel: Homebrew never asked for VS Code" "^brew .*visual-studio-code"
t "Intel: OpenCode add-on added (code inside the app)" "^code --install-extension sst-dev.opencode$"
REC="$HOME/Library/Application Support/MetaScience/installed.tsv"
grep -qxF "vscode	pkgdir	/Applications/Visual Studio Code.app" "$REC" 2>/dev/null && { echo "PASS Intel: VS Code recorded"; pass=$((pass+1)); } || { echo "MISS Intel: VS Code recorded"; failn=$((failn+1)); }
grep -qxF "vscode	vsext	ms-python.python" "$REC" 2>/dev/null && { echo "PASS Intel: Python add-on recorded"; pass=$((pass+1)); } || { echo "MISS Intel: Python add-on recorded"; failn=$((failn+1)); }
grep -qF "Visual Studio Code.app/Contents/Resources/app/bin" "$HOME/.zprofile" && { echo "PASS Intel: VS Code's code command on PATH"; pass=$((pass+1)); } || { echo "MISS Intel: VS Code's code command on PATH"; failn=$((failn+1)); }
o "Node unpacked and on PATH"        "OK    node  (installed (v22.9.9))"
o "Homebrew skipped with reason"     "not used on Intel Macs"
grep -q '.local/share/node/bin' "$HOME/.zprofile" && { echo "PASS node PATH in .zprofile"; pass=$((pass+1)); } || { echo "MISS node PATH in .zprofile"; failn=$((failn+1)); }
# An old Intel R: its receipt is forgotten before the CRAN installer runs, so the old R stays (d-8f5f6e class)
printf '#!/bin/bash\necho "R version 4.2.3 (2023-03-15)"\n' > "$STUB/R"; chmod +x "$STUB/R"
mk pkgutil 'if [ "$1" = --pkgs ]; then printf "org.R-project.x86_64.R.fw.pkg\norg.R-project.R.GUI.pkg\n"; fi; exit 0'
: > "$CALLS"; bash setup-mac.sh --yes --skip-ai --components=r > /tmp/run2.log 2>&1
fl="$(grep -n '^pkgutil --forget org.R-project.x86_64.R.fw.pkg$' "$CALLS" | head -1 | cut -d: -f1)"
il="$(grep -n '^installer -pkg .*R-4.6.10-x86_64.pkg' "$CALLS" | head -1 | cut -d: -f1)"
if [ -n "$fl" ] && [ -n "$il" ] && [ "$fl" -lt "$il" ]; then echo "PASS old Intel R: receipt forgotten before the installer"; pass=$((pass+1)); else echo "MISS old Intel R: receipt forgotten before the installer"; failn=$((failn+1)); fi
grep -q "old R 4.2 kept" /tmp/run2.log && { echo "PASS old Intel R: message says the old R stays"; pass=$((pass+1)); } || { echo "MISS old Intel R: message says the old R stays"; failn=$((failn+1)); }
# Quarto without GitHub (d-e4a52e), Intel route: Quarto's package comes from GitHub; when that fails, the Quarto
# inside the RStudio installed next is used; with no Quarto inside RStudio the failure is still reported.
rm -f "$STUB/quarto"
mk curl 'case " $* " in *" -w "*) echo 200; exit 0;; esac; url=""; out=""; prev=""; for a in "$@"; do case "$prev" in -o) out="$a";; esac; case "$a" in http*) url="$a";; esac; prev="$a"; done
case "$url" in *github.com*) exit 22;; esac; [ -n "$out" ] && : > "$out"; exit 0'
mk ditto 'mkdir -p "${@: -1}"; [ -d "$1" ] && cp -R "$1/." "${@: -1}/"; exit 0'
for has in yes no; do
  rm -rf /Applications/RStudio.app "$HOME"; mkdir -p "$HOME"
  if [ $has = yes ]; then mk hdiutil 'if [ "$1" = attach ]; then mkdir -p "$5/RStudio.app/Contents/Resources/app/quarto/bin"; printf "#!/bin/bash\necho 1.8.25\n" > "$5/RStudio.app/Contents/Resources/app/quarto/bin/quarto"; chmod +x "$5/RStudio.app/Contents/Resources/app/quarto/bin/quarto"; fi; exit 0'
  else mk hdiutil 'if [ "$1" = attach ]; then mkdir -p "$5/RStudio.app/Contents"; fi; exit 0'; fi
  : > "$CALLS"; bash setup-mac.sh --yes --skip-ai --components=quarto,rstudio > /tmp/run3.log 2>&1
  if [ $has = yes ]; then
    grep -q "OK.*Quarto.*the Quarto inside RStudio" /tmp/run3.log && { echo "PASS Intel, no GitHub: the Quarto inside RStudio is used"; pass=$((pass+1)); } || { echo "MISS Intel, no GitHub: the Quarto inside RStudio is used"; failn=$((failn+1)); }
    grep -qF "RStudio.app/Contents/Resources/app/quarto/bin" "$HOME/.zprofile" 2>/dev/null && { echo "PASS Intel, no GitHub: RStudio's Quarto on PATH"; pass=$((pass+1)); } || { echo "MISS Intel, no GitHub: RStudio's Quarto on PATH"; failn=$((failn+1)); }
  else
    grep -q "FAIL.*Quarto.*no Quarto inside RStudio" /tmp/run3.log && { echo "PASS Intel, no GitHub, no Quarto in RStudio: failure reported"; pass=$((pass+1)); } || { echo "MISS Intel, no GitHub, no Quarto in RStudio: failure reported"; failn=$((failn+1)); }
  fi
done
echo "RESULT pass=$pass miss=$failn"; [ $failn = 0 ]
