#!/usr/bin/env bash
set -o errexit
set -o nounset
set -o noclobber

# インストールする Kubernetes のマイナー版。pkgs.k8s.io はマイナー版ごとにリポジトリが分かれている
KUBERNETES_VERSION=v1.37
KUBERNETES_APT_KEYRING=/etc/apt/keyrings/kubernetes-apt-keyring.gpg
KUBERNETES_APT_SOURCE=/etc/apt/sources.list.d/kubernetes.list
# 旧版のスクリプトは、廃止された apt.kubernetes.io のリポジトリをこのファイルに追加していた
LEGACY_KUBERNETES_APT_SOURCE=/etc/apt/sources.list.d/kube.list

# 廃止されたリポジトリが残っていると apt-get update が毎回失敗するため、最初に取り除く
if grep -qs 'apt.kubernetes.io' "${LEGACY_KUBERNETES_APT_SOURCE}"; then
  sudo rm -f "${LEGACY_KUBERNETES_APT_SOURCE}"
fi

# Install Docker
sudo apt-get update -y
sudo apt-get install -y docker.io
sudo systemctl enable docker.service

# user settings
sudo gpasswd -a "${USER}" docker

# kubeadm と flannel が必要とするカーネルモジュールと sysctl の設定
printf '%s\n' overlay br_netfilter \
  | sudo tee /etc/modules-load.d/k8s.conf
sudo modprobe overlay
sudo modprobe br_netfilter
printf '%s\n' \
  'net.bridge.bridge-nf-call-iptables = 1' \
  'net.bridge.bridge-nf-call-ip6tables = 1' \
  'net.ipv4.ip_forward = 1' \
  | sudo tee /etc/sysctl.d/k8s.conf
sudo sysctl -p /etc/sysctl.d/k8s.conf

# Install kubeadm
sudo apt-get install -y ca-certificates curl gpg
# kubeadm などの導入を終える前に失敗したら、追加したリポジトリを取り除いて apt-get update が通る状態に戻す
trap 'sudo rm -f "${KUBERNETES_APT_SOURCE}"' EXIT
trap 'exit 1' HUP INT TERM
sudo mkdir -p -m 755 /etc/apt/keyrings
curl -fsSL "https://pkgs.k8s.io/core:/stable:/${KUBERNETES_VERSION}/deb/Release.key" \
  | sudo gpg --batch --yes --dearmor -o "${KUBERNETES_APT_KEYRING}"
echo "deb [signed-by=${KUBERNETES_APT_KEYRING}] https://pkgs.k8s.io/core:/stable:/${KUBERNETES_VERSION}/deb/ /" \
  | sudo tee "${KUBERNETES_APT_SOURCE}"
sudo apt-get update -y
sudo apt-get install -y kubeadm kubelet kubectl
sudo apt-mark hold kubeadm kubelet kubectl
trap - EXIT HUP INT TERM

# Initialize Kubernetes Cluster
# swap が有効だと kubelet が起動しないため、再起動後も無効のままになるよう /etc/fstab の swap の行もコメントアウトする
# （元のファイルは /etc/fstab.bak に残す）
sudo swapoff -a
sudo sed -E -i.bak 's/^([^#[:space:]][^[:space:]]*[[:space:]]+[^[:space:]]+[[:space:]]+swap([[:space:]].*)?)$/#\1/' /etc/fstab

sudo kubeadm init \
  --pod-network-cidr=10.244.0.0/16

mkdir -p $HOME/.kube
sudo cp -f /etc/kubernetes/admin.conf $HOME/.kube/config
sudo chown "$(id -u):$(id -g)" "$HOME/.kube/config"

# Install flannel resource
kubectl apply -f https://github.com/flannel-io/flannel/releases/latest/download/kube-flannel.yml

# Turn "standalone" on
kubectl taint nodes \
  --all node-role.kubernetes.io/control-plane-

# Trun "service" on
sudo systemctl enable kubelet.service
