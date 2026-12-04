# CLO835 Project: MySQL StatefulSet failover

## Introduction

This project deploys a three-replica MySQL StatefulSet on a kind cluster. Initially, mysql-0 is the asynchronous replication primary, while mysql-1 and mysql-2 are read replicas that connect to it through stable DNS names provided by a headless Service. Each Pod has its own persistent storage.

The project covers three parts:

- Build the system from raw Kubernetes manifests using a single bootstrap script
- Operate and rehearse replica recovery, manual primary promotion and data verification using the runbook
- Demonstrate recovery from an instructor-selected Pod failure and verify that every acknowledged write is preserved

## Prerequisites

Run the project on an EC2 host. The Terraform configuration is adapted from Lab2.

| Tool | Location | Purpose |
| --- | --- | --- |
| Terraform | Local computer | Create the EC2 host |
| Git | Local computer and EC2 | Download the repository |
| Docker | EC2 | Run the kind nodes |
| kind | EC2 | Create the Kubernetes cluster |
| kubectl | EC2 | Deploy and manage resources |
| OpenSSL | EC2 | Generate database passwords |

Configure AWS credentials and the EC2 key pair, then run from the local project folder:

```bash
terraform init
terraform apply
```

EC2 instances created using this repository automatically install the required tools through `master-init.sh.tftpl`. Otherwise, install the EC2 tools listed above manually.
Wait for cloud-init to finish before deployment. Reconnect SSH if Docker group permissions have not taken effect.

Follow the [runbook](runbook.md) for bootstrap deployment, health checks, Writer commands, recovery and rebuilding.

## Project Layout

```text
manifests/
  01-namespace.yaml         Project namespace
  03-configmap.yaml         MySQL settings and initialization/replication scripts
  04-headless-service.yaml  Stable Pod DNS names
  05-read-service.yaml      Shared read endpoint
  06-statefulset.yaml       MySQL Pods and per-Pod PVCs
templete/
  02-secret.yaml            Secret example with placeholder values
evidence/                   Rehearsal screenshots, terminal outputs and architecture
bootstrap.sh                Create the cluster, deploy MySQL and verify seed replication
writer.sh                   Insert rows and log confirmed writes
kind-config.yaml            One control-plane node and two worker nodes
main.tf                     EC2 infrastructure
variables.tf                Terraform inputs
master-init.sh.tftpl        Install EC2 prerequisites through cloud-init
runbook.md                  Deployment and recovery commands
```

## Architecture

![MySQL StatefulSet architecture](evidence/Architecture.png)

Each MySQL Pod mounts its own PVC at /var/lib/mysql. Replicas first import a mysqldump snapshot, then continuously apply asynchronous binary log events from the primary. ConfigMap and Secret resources provide configuration, scripts and credentials; primary promotion and Writer redirection are manual.

## Sources

- CLO835 Week02, Week07, Week10, Week12 and Week14 labs
- Assignment 1
- [kind installation](https://kind.sigs.k8s.io/docs/user/quick-start/#installing-from-release-binaries)
- [MySQL mysqldump](https://dev.mysql.com/doc/refman/8.0/en/mysqldump.html)
- [MySQL replication setup](https://dev.mysql.com/doc/refman/8.0/en/change-replication-source-to.html)
- [Kubernetes replicated MySQL tutorial](https://kubernetes.io/docs/tasks/run-application/run-replicated-stateful-application/)

The tutorial was adapted to use MySQL 8.0 and mysqldump instead of MySQL 5.7 and XtraBackup.
