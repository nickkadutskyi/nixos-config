# Builds this machine's system, deploys NixOS hosts, and reinstalls x2400
# (Server-ThinkPad-x240-0). Personal machines switch with `switch` instead.
#
#   make build                                 build this machine, don't activate
#   make deploy                                build x2400 on mba1, push to Xilo,
#                                              switch it
#   make deploy HOST=<ssh alias> NAME=<nixosConfiguration>   the same for
#                                              another NixOS host; stops when
#                                              HOST's hostname isn't NAME
#                                              unless FORCE=1
#   make x2400/deploy                          `deploy` for x2400, whatever HOST
#                                              and NAME say (BUILDER still works)
#   make kb-rog0-wsl/deploy                    build kb-rog0-wsl on itself and
#                                              switch it (BUILDER=mba1 builds
#                                              there and copies it over SSH)
#
# Reinstall x2400: boot it from the NixOS installer, set a root password with
# `passwd` on its console, and note its IP address. Then:
#
#   make x2400/install NIXADDR=<installer IP>  erase the disk, install a base
#                                              system with x2400's keys, reboot
#   make x2400/bootstrap NIXADDR=<x2400 IP>    switch to the full system
#
# The vm/* targets this file started from are gone; they're in
# https://github.com/mitchellh/nixos-config/blob/main/Makefile.

ifeq ($(filter oneshell,$(.FEATURES)),)
$(error Needs GNU Make 3.82 or later for .ONESHELL; this is $(MAKE_VERSION) (macOS's own make, before the first switch puts gnumake ahead of it). Run: nix run nixpkgs#gnumake -- $(MAKECMDGOALS))
endif

SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.ONESHELL:

MAKEFILE_DIR := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))

# nixos-config-private next to this checkout (~/Developer, or ~/.config on
# NixOS). Without it, `build` uses this repository; x2400 needs it.
PRIVATE ?= $(firstword $(wildcard $(MAKEFILE_DIR)/../nixos-config-private $(HOME)/.config/nixos-config-private))
FLAKE ?= $(or $(PRIVATE),$(MAKEFILE_DIR))

X2400 := Server-ThinkPad-x240-0
# Keep in sync with the LUKS device in machines/Server-ThinkPad-x240-0.nix.
X2400_LUKS_UUID := 8024f4f3-6d2b-4989-8d27-8b66b3865aa8
# The host `deploy` switches: its ssh alias and its nixosConfiguration in
# nixos-config-private.
HOST ?= x2400
NAME ?= $(X2400)
SYSTEM = path:$(PRIVATE)\#nixosConfigurations.$(NAME).config.system.build.toplevel
# x86_64-linux machine that builds the system, so the host keeps serving.
BUILDER ?= mba1
# Non-empty: deploy NAME to HOST even when HOST's hostname is something else.
FORCE ?=
NIXADDR ?=

# x2400's SSH host keys, in its 1Password vault. A reinstall puts both back
# so pinned host keys and the initrd keep working. SOPS uses the machine's
# own key in /var/lib/sops-nix, not these.
HOST_KEY := op://$(X2400)/x2400-host/private key?ssh-format=openssh
INITRD_KEY := op://$(X2400)/x2400-initrd-host/private key?ssh-format=openssh

# The installer, pinned to the key confirmed in x2400/trust; one connection,
# so its root password is asked once.
INSTALLER_KNOWN_HOSTS := /tmp/x2400-installer-known_hosts
INSTALLER_SSH = ssh -o UserKnownHostsFile=$(INSTALLER_KNOWN_HOSTS) -o GlobalKnownHostsFile=/dev/null \
	-o StrictHostKeyChecking=yes -o ControlMaster=auto -o ControlPath=/tmp/x2400-installer-%C \
	-o ControlPersist=10m root@$(NIXADDR)
# x2400 by address, checked against its pinned key (nixos-config-private's
# known_hosts), before Tailscale is up.
X2400_PIN := -o HostKeyAlias=x2400 -o GlobalKnownHostsFile=~/.ssh/known_hosts.d/home \
	-o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=yes

# Sets $override to build with this checkout instead of the nixos-config that
# the private flake.lock pins, by the same rule as `switch`: when this checkout
# has uncommitted changes, is ahead of the lock, or has diverged from it, but
# not when it's behind, which would undo changes already in the lock. path:
# (not git+file:) so files git doesn't track yet are included too.
define public_override
override=()
lock=$$(jq -r '.nodes["nixos-config"].locked.rev // empty' "$(PRIVATE)/flake.lock")
head=$$(git -C "$(MAKEFILE_DIR)" rev-parse HEAD)
is_ancestor() { git -C "$(MAKEFILE_DIR)" merge-base --is-ancestor "$$1" "$$2" 2>/dev/null; }
why=
if [ -n "$$(git -C "$(MAKEFILE_DIR)" status --porcelain)" ]; then why="it has uncommitted changes"
elif [ -z "$$lock" ] || [ "$$head" = "$$lock" ]; then :
elif is_ancestor "$$lock" "$$head"; then why="it's ahead of the lock ($${lock:0:12})"
elif is_ancestor "$$head" "$$lock"; then echo "local nixos-config is behind the lock ($${lock:0:12}), using the lock"
else why="it has diverged from the lock ($${lock:0:12}), so changes only in the lock are missing"
fi
if [ -n "$$why" ]; then
  override=(--override-input nixos-config "path:$(MAKEFILE_DIR)")
  echo "using the local nixos-config: $$why"
fi
endef

# Shows the progress of a Nix command that runs with --log-format
# internal-json and pipes its stderr here, as `switch` does: rom draws it
# locally, so the remote host doesn't need rom. Determinate Nix adds tracing
# records (types 10113 and 10114) that rom ignores with a warning, so they're
# dropped first. Before a switch puts rom on PATH, it runs from nixpkgs.
ROM = grep --line-buffered -v '"type":1011[34][,}]' | $(or $(shell command -v rom),nix run nixpkgs\#rom --)

# Builds NAME's system on BUILDER and sets $out. The out-link keeps it there,
# and gives the path, since rom takes the build's output.
# nix copy evaluates and copies the derivations in one process: Nix keeps a
# temporary GC root on each .drv it writes until that process exits, so a
# garbage collection here can't delete them before BUILDER has them, and
# nothing is left rooted afterwards. --no-eval-cache makes it write them:
# the cache can return a drvPath whose .drv files were already collected.
define build_system
$(public_override)
drv=$$(nix eval --raw $${override[@]+"$${override[@]}"} "$(SYSTEM).drvPath")
nix copy --no-eval-cache $(COPY_FLAGS) --derivation --to ssh-ng://$(BUILDER) $${override[@]+"$${override[@]}"} "$(SYSTEM)"
ssh $(BUILDER) "nix build --log-format internal-json --out-link .cache/$(HOST)-system '$$drv^*'" 2>&1 | $(ROM)
out=$$(ssh $(BUILDER) "readlink -e .cache/$(HOST)-system")
echo "built $$out on $(BUILDER)"
endef

.PHONY: build deploy kb-rog0-wsl/deploy x2400/deploy x2400/trust x2400/install x2400/keys x2400/bootstrap require-private require-addr

build:
	host=$$(scutil --get LocalHostName 2>/dev/null || hostname -s)
	if [ "$$(uname)" = Darwin ]; then
	  attr=darwinConfigurations.$$host.system
	else
	  attr=nixosConfigurations.$$host.config.system.build.toplevel
	fi
	override=()
	if [ -n "$(PRIVATE)" ]; then
	$(public_override)
	fi
	echo "building $$attr from $(FLAKE)"
	nix build --no-link --print-out-paths $${override[@]+"$${override[@]}"} "path:$(FLAKE)#$$attr"

# Deploys the private checkout as it is, uncommitted changes included. The
# host fetches the system from Xilo; -t lets sudo ask there (x2400
# doesn't). Each nixosConfiguration is named after its host's hostname, so a
# mismatch means HOST was set without NAME (or the reverse).
deploy: require-private
	cache=https://xilo.kdtsk.com/c/nick/nick-main
	remote=$$(ssh $(HOST) hostname)
	if [ "$$remote" != "$(NAME)" ]; then
	  if [ -z "$(FORCE)" ]; then
	    echo "$(HOST) is $$remote, not $(NAME): set NAME=$$remote, or FORCE=1 to deploy $(NAME) to it anyway" >&2
	    exit 1
	  fi
	  echo "FORCE: deploying $(NAME) to $(HOST) ($$remote)"
	fi
	$(build_system)
	# A host that builds for itself (BUILDER=$(HOST), e.g. x2400 with mba1
	# away) already has the complete build in its local store.
	if [ "$(BUILDER)" != "$(HOST)" ]; then
	  ssh $(BUILDER) "xilo-publish push nick/nick-main '$$out'"
	  ssh -t $(HOST) "sudo nix path-info --store '$$cache' --option narinfo-cache-negative-ttl 0 '$$out'"
	fi
	# Fetches the system with rom showing the downloads. Without -t, so its log
	# comes back on its own; sudo doesn't ask on x2400.
	ssh $(HOST) "sudo -n nix-store --realise --log-format internal-json --option max-jobs 0 --option builders '' \
	  --option require-sigs true --option narinfo-cache-negative-ttl 0 \
	  --option substituters '$$cache https://cache.nixos.org/' --option extra-substituters '' '$$out' 2>&1 >/dev/null" | $(ROM)
	# Activates in its own systemd unit, as nixos-rebuild and `switch` do, so a
	# dropped SSH connection can't stop it halfway.
	ssh -t $(HOST) "sudo nix-env -p /nix/var/nix/profiles/system --set $$out \
	  && sudo systemd-run -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER --collect --no-ask-password \
	    --pipe --quiet --service-type=exec --unit=nixos-rebuild-switch-to-configuration \
	    $$out/bin/switch-to-configuration switch"
	# Rex's home-manager module keeps rex.service running across a switch
	# (X-SwitchMethod=keep-old), since restarting it ends the programs in its
	# panes. So say when it still runs an older Rex than its unit. ExecStart
	# reads "{ path=/nix/store/...-rex-VERSION/bin/rex ; argv[]=... }".
	rex=$$(ssh $(HOST) 'pid=$$(systemctl --user show rex.service -p MainPID --value 2>/dev/null); \
	  [ "$${pid:-0}" != 0 ] || exit 0; want=$$(systemctl --user show rex.service -p ExecStart --value); \
	  want=$${want#*path=}; echo "$$(readlink /proc/$$pid/exe) $${want%% *}"') || rex=""
	read -r running wanted <<<"$$rex" || true
	if [ -n "$${running:-}" ] && [ -n "$${wanted:-}" ] && [ "$$running" != "$$wanted" ]; then
	  rex_name() { local d=$${1%/bin/rex}; d=$${d##*/}; echo "$${d#*-}"; }
	  echo "rex.service on $(HOST) still runs $$(rex_name "$$running"), not $$(rex_name "$$wanted")." >&2
	  echo "  Restarting it ends the programs in $(HOST)'s Rex panes; they come back with new shells." >&2
	  echo "  When nothing there needs to keep running, run:" >&2
	  echo "    ssh $(HOST) systemctl --user restart rex.service" >&2
	fi

x2400/deploy: override HOST := x2400
x2400/deploy: override NAME := $(X2400)
x2400/deploy: deploy

# kb-rog0-wsl has no Xilo token, so it can't fetch its system from Xilo as
# `deploy` does. It builds its own, or this machine copies the result over from
# BUILDER. mba1 doesn't sign what it builds, hence --no-check-sigs, which works
# because nick is trusted on kb-rog0-wsl.
kb-rog0-wsl/deploy: override HOST := kb-rog0-wsl
kb-rog0-wsl/deploy: override NAME := kb-rog0-wsl
kb-rog0-wsl/deploy: BUILDER := kb-rog0-wsl
# Flake inputs that this machine got from Xilo only have Xilo's signature,
# which kb-rog0-wsl doesn't trust.
kb-rog0-wsl/deploy: COPY_FLAGS := --no-check-sigs
kb-rog0-wsl/deploy: require-private
	$(build_system)
	if [ "$(BUILDER)" != "$(HOST)" ]; then
	  nix copy --no-check-sigs --from ssh-ng://$(BUILDER) --to ssh-ng://$(HOST) "$$out"
	fi
	# In its own systemd unit, like `deploy`.
	ssh $(HOST) "sudo nix-env -p /nix/var/nix/profiles/system --set $$out \
	  && sudo systemd-run -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER --collect --no-ask-password \
	    --pipe --quiet --service-type=exec --unit=nixos-rebuild-switch-to-configuration \
	    $$out/bin/switch-to-configuration switch"

# The installer gets a new host key on every boot, so compare it with the
# installer's screen before anything is sent to it.
x2400/trust: require-addr
	@key=$$(ssh-keyscan -T 10 -t ed25519 $(NIXADDR) 2>/dev/null)
	[ -n "$$key" ] || { echo "no SSH server at $(NIXADDR)" >&2; exit 1; }
	echo "The installer at $(NIXADDR) has key $$(ssh-keygen -lf - <<<"$$key" | awk '{print $$2}')."
	echo "On its console, run: ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub"
	read -rp "Do they match? [y/N] " ok
	[ "$$ok" = y ] || exit 1
	printf '%s\n' "$$key" > $(INSTALLER_KNOWN_HOSTS)

x2400/install: require-addr x2400/trust
	$(INSTALLER_SSH) 'test "$$(findmnt -no FSTYPE /)" = tmpfs' ||
	  { echo "$(NIXADDR) isn't running the NixOS installer" >&2; exit 1; }
	read -rp "Erase /dev/sda on $(NIXADDR)? Type ERASE: " ok
	[ "$$ok" = ERASE ]
	$(INSTALLER_SSH) -t '
	  set -euo pipefail
	  parted -s /dev/sda -- mklabel gpt
	  parted -s /dev/sda -- mkpart primary 512MB 100%
	  parted -s /dev/sda -- mkpart ESP fat32 1MB 512MB
	  parted -s /dev/sda -- set 2 esp on
	  sleep 1
	  cryptsetup luksFormat --uuid $(X2400_LUKS_UUID) /dev/sda1
	  cryptsetup open /dev/sda1 rootfs
	  pvcreate /dev/mapper/rootfs
	  vgcreate vg /dev/mapper/rootfs
	  lvcreate -L 10G -n swap vg
	  lvcreate -l 100%FREE -n root vg
	  mkfs.fat -F 32 -n boot /dev/sda2
	  mkfs.ext4 -L root /dev/vg/root
	  mkswap -L swap /dev/vg/swap
	  mount /dev/disk/by-label/root /mnt
	  mkdir -p /mnt/boot
	  mount /dev/disk/by-label/boot /mnt/boot
	  swapon /dev/vg/swap
	  nixos-generate-config --root /mnt
	'
	# A base system that root logs into with the personal machines' keys only.
	keys=$$(for m in mba0 mba1 mini0; do
	  printf '    "%s"\n' "$$(cat $(MAKEFILE_DIR)/users/nick/ssh/$$m.pub)"
	done)
	$(INSTALLER_SSH) 'cat > /mnt/etc/nixos/bootstrap.nix && sed -i "s|./hardware-configuration.nix|& ./bootstrap.nix|" /mnt/etc/nixos/configuration.nix' <<EOF
	{ lib, ... }:
	{
	  nix.settings.experimental-features = [ "nix-command" "flakes" ];
	  # The repository's name for it; nixos-generate-config may already set it.
	  boot.initrd.luks.devices.rootfs.device = lib.mkDefault "/dev/disk/by-uuid/$(X2400_LUKS_UUID)";
	  services.openssh = {
	    enable = true;
	    settings.PasswordAuthentication = false;
	    settings.KbdInteractiveAuthentication = false;
	    settings.PermitRootLogin = "prohibit-password";
	  };
	  users.users.root.openssh.authorizedKeys.keys = [
	$$keys
	  ];
	}
	EOF
	$(MAKE) --no-print-directory x2400/keys
	$(INSTALLER_SSH) 'nixos-install --no-root-passwd'
	read -rp "Installed. Remove the USB stick, then press Enter to reboot. " _
	$(INSTALLER_SSH) reboot || true
	rm -f $(INSTALLER_KNOWN_HOSTS)
	echo "Unlock the disk at x2400's console, then: make x2400/bootstrap NIXADDR=$(NIXADDR)"

# Copies x2400's host keys from 1Password into the installed system, before
# its first boot, so sshd never makes new ones.
x2400/keys: require-addr
	[ -s $(INSTALLER_KNOWN_HOSTS) ] || { echo "run make x2400/trust first" >&2; exit 1; }
	install_key() {
	  op read "$$1" | $(INSTALLER_SSH) "install -d -m 755 $$(dirname $$2) && umask 077 && cat > $$2 \
	    && ssh-keygen -y -f $$2 > $$2.pub && chmod 644 $$2.pub && ssh-keygen -lf $$2.pub"
	}
	install_key "$(HOST_KEY)" /mnt/etc/ssh/ssh_host_ed25519_key
	install_key "$(INITRD_KEY)" /mnt/etc/secrets/initrd/ssh_host_ed25519_key

# Xilo runs on x2400, so a fresh install has no cache: copy the system from
# BUILDER straight to x2400, then reboot into it.
# Always x2400's system, whatever HOST and NAME say.
x2400/bootstrap: override HOST := x2400
x2400/bootstrap: override NAME := $(X2400)
x2400/bootstrap: require-private require-addr
	$(build_system)
	ssh $(BUILDER) "NIX_SSHOPTS='$(X2400_PIN)' nix copy --to ssh-ng://root@$(NIXADDR) $$out"
	# In its own systemd unit, like `deploy`; --pipe waits for it to finish
	# before the reboot.
	ssh $(X2400_PIN) root@$(NIXADDR) "nix-env -p /nix/var/nix/profiles/system --set $$out \
	  && systemd-run -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER --collect --no-ask-password \
	    --pipe --quiet --service-type=exec --unit=nixos-rebuild-switch-to-configuration \
	    $$out/bin/switch-to-configuration boot \
	  && systemctl --no-block reboot"
	echo "x2400 is rebooting into the full system. Unlock its disk with ssh x2400_initrd,"
	echo "then log in as nick over the LAN and run: sudo tailscale up --advertise-tags=tag:server,tag:kadu"
	echo "Restore Postgres from S3 with restic-postgres (see the x2400 config)."

require-private:
	@[ -n "$(PRIVATE)" ] || { echo "x2400 is defined in nixos-config-private: clone it next to this repository" >&2; exit 1; }

require-addr:
	@[ -n "$(NIXADDR)" ] || { echo "set NIXADDR=<IP address>" >&2; exit 1; }
