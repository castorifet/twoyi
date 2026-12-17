The twoyi container does not enforce SELinux: the host's policy already
confines the whole app, and libselinux reports SELinux as disabled inside
the guest (no selinuxfs). Device policy files can be added here if the
build complains about unlabeled vendor files.
