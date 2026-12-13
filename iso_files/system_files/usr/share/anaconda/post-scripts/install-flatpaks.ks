%post --erroronfail --nochroot
set -eoux pipefail
deployment="$(ostree rev-parse --repo=/mnt/sysimage/ostree/repo ostree/1/1/0)"
target="/mnt/sysimage/ostree/deploy/default/deploy/$deployment.0/var/lib/"
mkdir -p "$target"
systemctl stop var-lib-flatpak.mount
# Don't sync SELinux labels security.selinux, makes rsync exit 23.
rsync -aAXUHK --filter='-x security.selinux' /var/lib/flatpak "$target"
sync
%end
