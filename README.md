# standalone_kubernetes_cluster

## Description

This simple shell script helps build a "standalone" Kubernetes cluster on an extra (eg, old) PC.

_Please contact me anytime if you have a problem or request! My information is posted at the bottom of this document._

## Dependencies

Currently only the **Ubuntu** distribution is supported.
Use the `apt-get` command.

The host must use cgroup v2, which Ubuntu 21.10 and later use by default.
The kubelet of Kubernetes 1.35 and later does not start on cgroup v1 by default, so the script exits without changing anything on a cgroup v1 host (for example, Ubuntu 20.04).

The script installs one Kubernetes minor version (`KUBERNETES_VERSION` in the script) and holds `kubeadm`, `kubelet`, and `kubectl` with `apt-mark hold`.
If they are held at an older minor version, for example after `sudo kubeadm reset` on a host built with an older version of the script, it exits without changing anything.
Run `sudo apt-mark unhold kubeadm kubelet kubectl` and run the script again.

If `kubeadm` or `kubelet` of a newer minor version is installed, held or not, the script also exits without changing anything, because `apt-get install` does not downgrade packages.
To install the version of the script, run `sudo apt-get remove --allow-change-held-packages kubeadm kubelet kubectl` and run the script again.

## Installation

All you have to do is run the following command:

```bash
curl -o - "https://raw.githubusercontent.com/genzouw/standalone_kubernetes_cluster/main/install_a_standalone_kubernetes_cluster.sh" | sh -
```

## Usage

**\*This script disables swap with `sudo swapoff -a` and adds the `noauto` option to the swap entries in `/etc/fstab`, so swap stays disabled after a reboot (the original file is saved as `/etc/fstab.bak`). If you want to keep the swap function enabled, you cannot use this script.**

Usage is very simple!
Just run this shell script.

```bash
./install_a_standalone_kubernetes_cluster.sh
```

## Configuration

The user running the script must have permission to execute the `sudo` command.
If possible, try to run without a password.

## License

This software is released under the MIT License, see LICENSE.

## Author Information

[genzouw](https://genzouw.com)

- Twitter : @genzouw ( <https://twitter.com/genzouw> )
- Facebook : genzouw ( <https://www.facebook.com/genzouw> )
- LinkedIn : genzouw ( <https://www.linkedin.com/in/genzouw/> )
- Gmail : <genzouw@gmail.com>
