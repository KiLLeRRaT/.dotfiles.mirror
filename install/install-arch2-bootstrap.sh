#!/bin/bash
# DOWNLOADS JUST THE install-arch2 SCRIPTS INTO THE CURRENT DIRECTORY, SO A FRESH ARCH ISO BOOT DOESN'T NEED THE
# WHOLE REPO. USAGE: curl -fsSLO <url of this file> && bash install-arch2-bootstrap.sh
set -e

BASE_URL="https://raw.githubusercontent.com/KiLLeRRaT/.dotfiles.mirror/refs/heads/master/install"
FILES=(
	install-arch2.run.sh
	install-arch2.variables.sh
	install-arch2.10-partition.sh
	install-arch2.20-mount.sh
	install-arch2.30-install.sh
	install-arch2.50-arch-chroot.sh
	install-arch2.90-umount.sh
	update-archiso.sh
	snapper-restore-root.sh
	efi-boot-entries.sh
	mount-install-env.sh
	umount-install-env.sh
	rescue-arch.sh
)

# THE ARCH ISO'S COPY-ON-WRITE OVERLAY DEFAULTS TO 256M, WHICH FILLS UP WHEN CLONING AND INSTALLING TOOLS
if mountpoint -q /run/archiso/cowspace; then
	mount -o remount,size=512M /run/archiso/cowspace
fi

for file in "${FILES[@]}"; do
	echo "Downloading $file"
	# -f: FAIL ON A 404 INSTEAD OF SAVING THE ERROR PAGE AS A SCRIPT. THE QUERY STRING DODGES CACHED COPIES
	curl -fsSL -H 'Cache-Control: no-cache, no-store' -o "$file" "$BASE_URL/$file?$(date +%s)"
	chmod u+x "$file"
done

echo "Done. Start the install with: ./install-arch2.run.sh"
