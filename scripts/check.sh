#!/usr/bin/env bash
set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -R deploy infra "$tmp/"
cd "$tmp"

cat > terraform.rc <<'CONFIG'
provider_installation {
  network_mirror { url = "https://terraform-mirror.mcs.mail.ru/" }
}
CONFIG
export TF_CLI_CONFIG_FILE=${TF_CLI_CONFIG_FILE:-"$tmp/terraform.rc"}

for dir in infra/terraform infra/platform; do
  terraform -chdir="$dir" init -backend=false
  terraform -chdir="$dir" validate
done

helm_download() {
  helm "$@" || helm "$@"
}

k8s=1.35.6
cd deploy
for chart in assistant inference storage; do
  helm_download dependency build "$chart"
  for env in dev prod; do
    values="$chart/values-$env.yaml"
    helm lint "$chart" -f "$values" --kube-version "$k8s"
    helm template "$chart" "./$chart" -f "$values" --kube-version "$k8s" |
      kubeconform -strict -summary -kubernetes-version "$k8s"
  done
done

cd ../infra/platform
for chart in base istiod gateway; do
  helm_download pull "$chart" --untar --version 1.32.1 --repo https://blob.istio.io/istio-release/charts
done
helm_download pull kube-prometheus-stack --untar --version 96.2.1 --repo https://prometheus-community.github.io/helm-charts

helm template istio-base ./base -n istio-system --kube-version "$k8s" >/dev/null
for env in dev prod; do
  if [[ $env == dev ]]; then
    size=replicaCount=1,resources.requests.cpu=250m,resources.requests.memory=256Mi
    subnet=10.10.1.0/24
  else
    size=replicaCount=3,resources.requests.cpu=300m,resources.requests.memory=320Mi
    subnet=10.20.1.0/24
  fi

  helm template istiod ./istiod -n istio-system --kube-version "$k8s" -f cluster/istiod.yaml --set "$size" >/dev/null
  gateway=(helm template istio-ingressgateway ./gateway -n istio-system --kube-version "$k8s"
           -f cluster/gateway.yaml --set "$size")
  "${gateway[@]}" --set 'service.loadBalancerSourceRanges[0]=0.0.0.0/0' >/dev/null
  "${gateway[@]}" --set "service.loadBalancerSourceRanges[0]=$subnet" \
    --set-string 'service.annotations.service\.beta\.kubernetes\.io/openstack-internal-load-balancer=true' >/dev/null

  helm template monitoring ./kube-prometheus-stack -n monitoring --include-crds \
    --kube-version "$k8s" -f "monitoring-values-$env.yaml" > monitoring.yaml
  for crd in prometheuses servicemonitors podmonitors prometheusrules; do
    grep -Fxq "  name: $crd.monitoring.coreos.com" monitoring.yaml
  done
  grep -Fxq 'kind: Deployment' monitoring.yaml
  grep -Fxq '  name: monitoring-kube-prometheus-operator' monitoring.yaml
  grep -Fxq 'kind: Prometheus' monitoring.yaml
  echo "Istio и Prometheus ($env) OK"
done
