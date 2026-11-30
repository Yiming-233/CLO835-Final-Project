#!/bin/bash
# Run from the project folder on the EC2 host.
set -euo pipefail

echo "Bootstrap starting..."

# Project names.
STUDENT_ID="101753267"
NAMESPACE="mysql-${STUDENT_ID}"
SECRET_NAME="mysql-secrets-${STUDENT_ID}"

# Create the cluster and wait for the nodes.
kind create cluster --image kindest/node:v1.35.8 --config kind-config.yaml --wait 180s

kubectl wait --for=condition=Ready nodes --all --timeout=180s

kubectl get nodes -o wide
kubectl get storageclass standard

# Fill the project placeholders.
sed -i "s/\${NAMESPACE}/$NAMESPACE/g" manifests/*.yaml
sed -i "s/\${SECRET_NAME}/$SECRET_NAME/g" manifests/*.yaml

# Create the Namespace before the Secret.
kubectl apply -f manifests/01-namespace.yaml

# Generate passwords and create the Secret.
kubectl create secret generic "$SECRET_NAME" \
  -n "$NAMESPACE" \
  --from-literal=root-password="$(openssl rand -hex 16)" \
  --from-literal=replication-password="$(openssl rand -hex 16)" \
  --dry-run=client -o yaml | kubectl apply -f -

# Apply the ConfigMap, Services and StatefulSet.
kubectl apply -f manifests/

# Wait for MySQL initialization, then show the Pods and storage.
kubectl rollout status statefulset/mysql -n "$NAMESPACE" --timeout=300s
kubectl get pods,pvc -n "$NAMESPACE"

# Check replication on both initial replicas.
kubectl exec mysql-1 -n "$NAMESPACE" -c mysql -- sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SHOW REPLICA STATUS\G"'
kubectl exec mysql-2 -n "$NAMESPACE" -c mysql -- sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SHOW REPLICA STATUS\G"'

# Create the table and insert five student-ID rows.
kubectl exec -i mysql-0 -n "$NAMESPACE" -c mysql -- \
  sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD"' <<SQL
CREATE DATABASE IF NOT EXISTS clo835;
USE clo835;

CREATE TABLE IF NOT EXISTS students (
  seq BIGINT AUTO_INCREMENT PRIMARY KEY,
  student_id VARCHAR(20) NOT NULL,
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

INSERT INTO students (student_id) VALUES
('${STUDENT_ID}'),
('${STUDENT_ID}'),
('${STUDENT_ID}'),
('${STUDENT_ID}'),
('${STUDENT_ID}');
SQL

# Wait until mysql-2 contains all five seed rows.
until kubectl exec mysql-2 -n "$NAMESPACE" -c mysql -- sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SELECT COUNT(*) FROM clo835.students WHERE seq BETWEEN 1 AND 5;"' | grep -qx '5'; do
  sleep 2
done

kubectl exec mysql-2 -n "$NAMESPACE" -c mysql -- sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" --table -e "SELECT seq, student_id, created_at FROM clo835.students ORDER BY seq;"'

# Display the elapsed deployment time.
echo "Bootstrap completed in $SECONDS seconds."
