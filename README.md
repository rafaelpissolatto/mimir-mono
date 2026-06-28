# Mimir Monolithic

Deploy [Grafana Mimir](https://grafana.com/oss/mimir/) in **monolithic mode** on a local [Kind](https://kind.sigs.k8s.io/) Kubernetes cluster, with self-monitoring via Grafana Alloy.

## Architecture

- **Mimir** - monolithic mode (`-target=all`) as a 3-replica StatefulSet with HPA autoscaling
- **MinIO** - S3-compatible object storage for blocks, alertmanager, and ruler
- **Grafana** - pre-configured with Mimir as Prometheus datasource
- **Alloy** - 3 instances scraping Mimir & Grafana metrics, remote-writing back to Mimir
- **Prometheus Operator** - manages ServiceMonitor CRDs for declarative target discovery

## Prerequisites

- [Kind](https://kind.sigs.k8s.io/docs/user/quick-start/) v0.20+
- [Helm](https://helm.sh/docs/intro/install/) v3.12+
- [kubectl](https://kubernetes.io/docs/tasks/tools/) v1.27+
- [Docker](https://docs.docker.com/engine/install/)

## Quick Start

```bash
# Create Kind cluster and deploy everything
make setup

# Port-forward Grafana
make port-grafana

# Port-forward Mimir
make port-mimir
```

## Make Targets

| Target | Description |
|---|---|
| `setup` | Full deployment: Kind -> Metrics Server -> MinIO -> Mimir -> Grafana -> Alloy |
| `clean` | Delete Kind cluster |
| `test` | Validate Mimir endpoints and metric ingestion |
| `port-grafana` | Forward Grafana (3000) |
| `port-mimir` | Forward Mimir HTTP (8080) |
| `deploy-alloy` | Deploy alloy-operator and alloy instances |
| `validate-alloy` | Run 7-step alloy validation checks |
| `logs` | Tail logs from all monitoring pods |

## Project Structure

```
charts/mimir-monolithic/   # Custom Helm chart for Mimir
charts/alloy-operator/     # Wrapper chart for Grafana Alloy Operator
charts/prometheus-operator/ # Wrapper chart for kube-prometheus-stack
manifests/alloy/           # Alloy CRs and ServiceMonitors
minio/                     # MinIO deployment manifests
grafana/                   # Grafana Helm values
kind/                      # Kind cluster configuration
scripts/                   # Automation and test scripts
metric-server/             # Kubernetes Metrics Server manifest
```

## Grafana Access

1. Run `make port-grafana`
2. Open http://localhost:3000
3. Default credentials: `admin` / `prom-operator`
