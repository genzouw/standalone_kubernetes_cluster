#!/bin/sh
# README の手順は sh（Ubuntu では dash）で実行するため、POSIX sh の範囲で書く
set -o errexit
set -o nounset
set -o noclobber
# ダウンロードが途中で切れても一部だけが実行されないように、本体全体を { } で囲む
# sh は閉じ括弧まで読み終えるまで中のコマンドを実行しないため、コマンドは括弧の中に書く
{

# Install Docker
sudo apt-get update -y
sudo apt-get install -y docker.io
sudo systemctl enable docker.service

# user settings
sudo gpasswd -a "${USER}" docker

# Install kubeadm
sudo apt-get install -y gnupg gnupg2
curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg \
  | sudo apt-key add -
echo "deb http://apt.kubernetes.io/ kubernetes-xenial main" \
  | sudo tee /etc/apt/sources.list.d/kube.list
sudo apt-get update -y
sudo apt-get install -y kubeadm kubelet kubectl

# Initialize Kubernetes Cluster
sudo swapoff -a

sudo kubeadm init \
  --pod-network-cidr=10.244.0.0/16

mkdir -p $HOME/.kube
sudo cp -f /etc/kubernetes/admin.conf $HOME/.kube/config
sudo chown "$(id -u):$(id -g)" "$HOME/.kube/config"

# 環境変数 KUBECONFIG が別のファイルを指していても、以降の kubectl が作成したクラスタを操作するように固定する
export KUBECONFIG="$HOME/.kube/config"

# Install flannel resource
kubectl apply -f https://raw.githubusercontent.com/coreos/flannel/master/Documentation/kube-flannel.yml

# Turn "standalone" on
kubectl taint nodes \
  --all node-role.kubernetes.io/master-

# Trun "service" on
sudo systemctl enable kubelet.service
}
