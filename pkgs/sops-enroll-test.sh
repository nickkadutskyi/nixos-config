#!/usr/bin/env bash
# Run from the public checkout with bash pkgs/sops-enroll-test.sh.
# Use disposable identities instead of 1Password and the root-owned key.
set -euo pipefail
umask 077
out=$(nix build --no-link --print-out-paths --impure --expr '
  let
    pkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
    edit = pkgs.writeShellScriptBin "sops-edit" "exec ${pkgs.sops}/bin/sops \"$@\"";
  in import ./pkgs/sops-enroll.nix { pkgs = pkgs // { sops-edit = edit; }; }')
enroll=$out/bin/sops-enroll
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
export fixture
mkdir "$fixture/bin"
cat >"$fixture/bin/sudo" <<'EOF'
#!/usr/bin/env bash
set -eu
case "$1" in
  */*-sops-machine-key) age-keygen -y "$fixture/machine" ;;
  -v) exit 0 ;;
  -n)
    case "$2" in
      */stat) if [[ $5 == /var/lib/sops-nix ]]; then echo 0:700; else echo 0:600:1; fi ;;
      */age-keygen) age-keygen -y "$fixture/machine" ;;
      */env) shift; exec "${@/SOPS_AGE_KEY_FILE=\/var\/lib\/sops-nix\/key.txt/SOPS_AGE_KEY_FILE=$fixture/machine}" ;;
      *) exit 2 ;;
    esac ;;
  *) exit 2 ;;
esac
EOF
cat >"$fixture/bin/cp" <<'EOF'
#!/usr/bin/env bash
set -eu
# Fail after the new entry, policy and first encrypted file were installed.
if [[ ${fail:-} && $2 == */new/secrets/personal/b.yaml ]]; then touch "$fixture/interrupted"; exit 1; fi
if [[ ${fail:-} == recovery && $2 == */old/secrets/personal/a.yaml ]]; then exit 1; fi
exec "$real_cp" "$@"
EOF
chmod +x "$fixture/bin/"*
export real_cp=$(command -v cp)
export PATH="$fixture/bin:$PATH"
export SOPS_AGE_KEY_FILE=$fixture/admin
unset SOPS_AGE_KEY SOPS_AGE_KEY_CMD SOPS_AGE_SSH_PRIVATE_KEY_CMD
age-keygen -pq >"$fixture/admin" 2>/dev/null
age-keygen -pq >"$fixture/machine" 2>/dev/null
git init -q "$fixture/repo"
cd "$fixture/repo"
git remote add origin git@github.com:nickkadutskyi/nixos-config-private.git
host=$(hostname)
cat >flake.nix <<EOF
{
  outputs = { nixos-config, ... }: {
    darwinConfigurations = {};
    nixosConfigurations."$host" = nixos-config.mkSystem "$host" {
      system = "x86_64-linux";
      roles = [
        "personal"
      ];
    };
  };
}
EOF
mkdir -p secrets/{recipients/legacy,personal}
age-keygen -y "$fixture/admin" >secrets/recipients/admin
age-keygen 2>/dev/null | age-keygen -y >secrets/recipients/legacy/personal
"$enroll" --sync --yes
for f in secrets/personal/{a,b}.yaml; do
  echo 'value: example' | sops encrypt --filename-override "$f" >"$f"
done
git add .
entry=secrets/recipients/personal/$host
if "$enroll" --server --yes; then exit 1; fi
if fail=apply "$enroll" --yes; then exit 1; fi
git diff --exit-code --stat
[[ -f $fixture/interrupted && ! -e $entry && ! -e .git/sops-enroll ]]
if fail=recovery "$enroll" --yes; then exit 1; fi
[[ -f .git/sops-enroll/ready ]]
cp secrets/personal/a.yaml "$fixture/written"
echo '# independent edit' >>secrets/personal/a.yaml
if "$enroll" --recover; then exit 1; fi
grep -Fxq '# independent edit' secrets/personal/a.yaml
cp "$fixture/written" secrets/personal/a.yaml
"$enroll" --recover
git diff --exit-code --stat
[[ ! -e $entry ]]
"$enroll" --yes
printf '%s # laptop\n' "$(cat "$entry")" >"$entry"
"$enroll" --sync --yes
git add .
"$enroll" --yes
git diff --exit-code --stat
age-keygen -pq >"$fixture/machine" 2>/dev/null
if "$enroll" --yes; then exit 1; fi
git diff --exit-code --stat
