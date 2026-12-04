#!/bin/bash
# Write to the selected primary and log confirmed IDs
set -euo pipefail

STUDENT_ID="101753267"
NAMESPACE="mysql-${STUDENT_ID}"

# Find the current primary by label
PRIMARY_POD=$(kubectl get pods -n "$NAMESPACE" -l role=primary -o jsonpath='{.items[0].metadata.name}')

echo "Writing to $PRIMARY_POD. Press Ctrl+C to stop."

# Loop adapted from Week14/localMachine.sh
while sleep 1; do
  # Insert and retrieve the generated ID in the same connection
  if seq=$(kubectl exec -i "$PRIMARY_POD" -n "$NAMESPACE" -c mysql -- sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -N -B' <<SQL
INSERT INTO clo835.students (student_id) VALUES ('$STUDENT_ID');
SELECT LAST_INSERT_ID();
SQL
); then
    # Save an ID only after MySQL reports success
    echo "$(date -Is) pod=$PRIMARY_POD seq=$seq student=$STUDENT_ID" | tee -a writer-ack.log
  else
    # A lost response may hide a committed write; stop before retrying
    echo "Write result uncertain. Stop and check the database." >&2
    exit 1
  fi
done
