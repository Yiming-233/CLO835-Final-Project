# Runbook

Prepare the EC2 host using the [README prerequisites](README.md#prerequisites), then follow the commands below.

## Run Bootstrap

Connect terminal A and terminal B to the same EC2 host using the `public_ip` output from Terraform:

```bash
ssh -i <your-key.pem> ubuntu@<EC2-public-IP>
```

**Terminal A**

Download the repository and verify its commit:

```bash
git clone https://github.com/Yiming-233/CLO835-Final-Project.git
cd CLO835-Final-Project
git log -1
```

From a fresh project folder with no existing kind cluster, run:

```bash
./bootstrap.sh
```

Show the five seed rows on mysql-0: 
```bash
kubectl exec mysql-0 -n mysql-101753267 -c mysql -- sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" --table -e "SELECT seq, student_id, created_at FROM clo835.students WHERE seq BETWEEN 1 AND 5 ORDER BY seq;"'
```

**Terminal B**

After terminal A has downloaded the repository, enter the project folder:

```bash
cd ~/CLO835-Final-Project
```

**Expected output:**

- Terminal A displays the current commit
- Bootstrap creates three Ready MySQL Pods and three Bound PVCs
- Five seed rows are displayed from mysql-2
- Bootstrap displays its elapsed time
- Both terminals are in the project folder

Click here for [sample](evidence/00-bootstrap.png).

## 1. Verify replication health

**Terminal A**

Check mysql-1:
```bash
kubectl exec mysql-1 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SHOW REPLICA STATUS\G"' | grep -E 'Source_Host:|Relay_Source_Log_File:|Exec_Source_Log_Pos:|Replica_IO_Running:|Replica_SQL_Running:|Seconds_Behind_Source:|Last_IO_Error:|Last_SQL_Error:'
```

**Terminal B**

Check mysql-2:

```bash
kubectl exec mysql-2 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SHOW REPLICA STATUS\G"' | grep -E 'Source_Host:|Relay_Source_Log_File:|Exec_Source_Log_Pos:|Replica_IO_Running:|Replica_SQL_Running:|Seconds_Behind_Source:|Last_IO_Error:|Last_SQL_Error:'
```

**Expected output:**

Both replicas show:

- `Source_Host` is `mysql-0.mysql-h`
- `Replica_IO_Running` and `Replica_SQL_Running` are `Yes`
- `Seconds_Behind_Source` returns to `0`
- `Last_IO_Error` and `Last_SQL_Error` are empty

Click here for [sample](evidence/01-replication.png).

## 2. Start Writer and check data

**Terminal A**
Start Writer to insert one row per second with a timestamp, sequence number and your student ID; leave it running (Ctrl+C to stop):
```bash
./writer.sh 2>&1 | grep -vF 'mysql: [Warning] Using a password on the command line interface can be insecure.'
```
Writer selects the Pod labelled role=primary when it starts.

**Terminal B**

Check the latest sequence number and row count on the primary and a replica:

```bash
kubectl exec mysql-0 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SELECT MAX(seq), COUNT(*) FROM clo835.students;"'
kubectl exec mysql-2 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SELECT MAX(seq), COUNT(*) FROM clo835.students;"'
```
**Expected output:**

- Terminal A shows successful writes with increasing sequence numbers
- MAX(seq) shows the highest sequence number stored in the queried Pod

Click here for [sample](evidence/02-writer.png).

## 3. Replica failure
### 3.1 Recreate the replica and check storage

If mysql-2 is the victim, replace mysql-1 and data-mysql-1 with mysql-2 and data-mysql-2 throughout section 3.

**Terminal A**

Writer remains running.

**Terminal B**

Record mysql-1's Pod and PVC/PV and delete it:

```bash
kubectl get pod mysql-1 -n mysql-101753267 -o wide
kubectl get pvc data-mysql-1 -n mysql-101753267
kubectl delete pod mysql-1 -n mysql-101753267
```

Wait for StatefulSet to recreate pod and check its storage and replication:

```bash
kubectl wait --for=condition=Ready pod/mysql-1 -n mysql-101753267 --timeout=180s
kubectl get pod mysql-1 -n mysql-101753267 -o wide
kubectl get pvc data-mysql-1 -n mysql-101753267
kubectl exec mysql-1 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SHOW REPLICA STATUS\G"' | grep -E 'Source_Host:|Relay_Source_Log_File:|Exec_Source_Log_Pos:|Replica_IO_Running:|Replica_SQL_Running:|Seconds_Behind_Source:|Last_IO_Error:|Last_SQL_Error:'
```

**Expected output:**

- mysql-1 is recreated and becomes Ready
- The PVC remains Bound to the same PV
- Source_Host remains mysql-0.mysql-h
- Both replication threads show Yes
- Seconds_Behind_Source returns to 0
- Both error fields are empty

Click here for [sample](evidence/03-1-replica-recovery.png).

### 3.2 Verify replica catch-up
**Terminal A**

Pause Writer with Ctrl+C, then check mysql-0:

```bash
kubectl exec mysql-0 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SELECT MAX(seq), COUNT(*) FROM clo835.students;"'
```

**Terminal B**

Check the recovered replica mysql-1:

```bash
kubectl exec mysql-1 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SELECT MAX(seq), COUNT(*) FROM clo835.students;"'
```

**Expected output:**

- Both Pods show matching `MAX(seq)` and `COUNT(*)` values after catch-up

Click here for [sample](evidence/03-2-catch-up.png).

## 4. Primary failure and promotion

### 4.1 Delete the primary Pod

**Terminal A**

Resume Writer and leave it running:

```bash
./writer.sh 2>&1 | grep -vF 'mysql: [Warning] Using a password on the command line interface can be insecure.'
```

**Terminal B**

Record the failure start time and delete mysql-0:

```bash
FAILOVER_START=$SECONDS
kubectl delete pod mysql-0 -n mysql-101753267
```

**Expected output:**

- mysql-0 is deleted
- Writer exits if a write fails; otherwise, stop it with Ctrl+C

Click here for [sample](evidence/04-1-primary-deletion.png).

### 4.2 Recover and fence the old primary

**Terminal A**

Writer remains stopped.

**Terminal B**

Wait for mysql-0 to recover, then prevent further client writes:

```bash
kubectl wait --for=condition=Ready pod/mysql-0 -n mysql-101753267 --timeout=180s
kubectl exec mysql-0 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SET PERSIST super_read_only=ON; SELECT @@read_only, @@super_read_only; SHOW MASTER STATUS;"'
```

**Expected output:**

- mysql-0 becomes Ready using its existing PVC
- `read_only` and `super_read_only` are both `1` (enabled)
- The old primary's binary log File and Position are displayed

Click here for [sample](evidence/04-2-old-primary.png).

### 4.3 Check replica catch-up

**Terminal A**

Keep Writer stopped, read the last acknowledged write and check mysql-1:

```bash
tail -n 1 writer-ack.log
kubectl exec mysql-1 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SHOW REPLICA STATUS\G"' | grep -E 'Source_Host:|Relay_Source_Log_File:|Exec_Source_Log_Pos:|Replica_IO_Running:|Replica_SQL_Running:|Seconds_Behind_Source:|Last_IO_Error:|Last_SQL_Error:'
```

**Terminal B**

Check mysql-2:

```bash
kubectl exec mysql-2 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SHOW REPLICA STATUS\G"' | grep -E 'Source_Host:|Relay_Source_Log_File:|Exec_Source_Log_Pos:|Replica_IO_Running:|Replica_SQL_Running:|Seconds_Behind_Source:|Last_IO_Error:|Last_SQL_Error:'
```

**Expected output:**

- Both replicas have applied mysql-0’s recorded File and Position
- Both replication threads are Yes, lag is 0, and error fields are empty

Click here for [sample](evidence/04-3-catch-up.png).

### 4.4 Promote mysql-1

**Terminal A**

Keep Writer stopped. After confirming both replicas have caught up, stop replication on both:
```bash
kubectl exec mysql-1 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "STOP REPLICA;"'
kubectl exec mysql-2 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "STOP REPLICA;"'
```

**Terminal B**

Remove mysql-1's old replication configuration and enable writes:

```bash
kubectl exec mysql-1 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "RESET REPLICA ALL; SET PERSIST super_read_only=OFF; SET PERSIST read_only=OFF; SELECT @@read_only, @@super_read_only; SHOW MASTER STATUS;"'
kubectl label pod mysql-1 -n mysql-101753267 role=primary --overwrite
kubectl get pods -n mysql-101753267 -L role
```

Enter the new primary's File and Position from this output:

```bash
read -p "New primary File: " LOG_FILE
read -p "New primary Position: " LOG_POS
```

**Expected output:**

- `read_only` and `super_read_only` are both `0` (disabled)
- The new primary's File and Position are displayed
- mysql-1 has role=primary; mysql-0 and mysql-2 have role=replica

Click here for [sample](evidence/04-4-promotion.png).

### 4.5 Repoint the replicas

**Terminal A**

Writer remains stopped.

**Terminal B**

Use a loop to point mysql-0 and mysql-2 to mysql-1:

```bash
for pod in mysql-0 mysql-2; do
  kubectl exec -i "$pod" -n mysql-101753267 -c mysql -- env LOG_FILE="$LOG_FILE" LOG_POS="$LOG_POS" bash <<'BASH'
mysql -uroot -p"$MYSQL_ROOT_PASSWORD" <<SQL
CHANGE REPLICATION SOURCE TO
  SOURCE_HOST='mysql-1.mysql-h',
  SOURCE_USER='repl',
  SOURCE_PASSWORD='$REPLICATION_PASSWORD',
  SOURCE_LOG_FILE='$LOG_FILE',
  SOURCE_LOG_POS=$LOG_POS,
  SOURCE_CONNECT_RETRY=10,
  GET_SOURCE_PUBLIC_KEY=1;
START REPLICA;
SQL
BASH
done
```

**Expected output:**

- Both commands complete without SQL errors

Click here for [sample](evidence/04-5-repoint.png).

### 4.6 Verify replication

**Terminal A**

With Writer stopped, check mysql-0:

```bash
kubectl exec mysql-0 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SHOW REPLICA STATUS\G"' | grep -E 'Source_Host:|Relay_Source_Log_File:|Exec_Source_Log_Pos:|Replica_IO_Running:|Replica_SQL_Running:|Seconds_Behind_Source:|Last_IO_Error:|Last_SQL_Error:'
```

**Terminal B**

Check mysql-2:

```bash
kubectl exec mysql-2 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SHOW REPLICA STATUS\G"' | grep -E 'Source_Host:|Relay_Source_Log_File:|Exec_Source_Log_Pos:|Replica_IO_Running:|Replica_SQL_Running:|Seconds_Behind_Source:|Last_IO_Error:|Last_SQL_Error:'
```

**Expected output:**

- Both replicas show `Source_Host: mysql-1.mysql-h`
- Both replication threads show `Yes`
- `Seconds_Behind_Source` returns to `0`
- Both error fields are empty

Click here for [sample](evidence/04-6-replication.png).

If a thread shows Connecting, wait and repeat the check. Continue to section 5 after replication is healthy.

## 5. Resume writes and verify zero data loss

### 5.1 Resume writes on the new primary

**Terminal A**

Start Writer on mysql-1, let several writes succeed, then stop it with Ctrl+C:

```bash
./writer.sh 2>&1 | grep -vF 'mysql: [Warning] Using a password on the command line interface can be insecure.'
```

**Terminal B**

After the first mysql-1 acknowledgement appears, calculate recovery time:

```bash
echo "Failover confirmed in $((SECONDS - FAILOVER_START)) seconds"
```

**Expected output:**

- Writes succeed on mysql-1 with increasing sequence numbers
- Recovery time is no more than 600 seconds

Click here for [sample](evidence/05-1-new-writes.png).

### 5.2 Count rows and verify zero data loss

Keep Writer stopped while comparing the two terminal outputs.

**Terminal A**

Display all confirmed writes:

```bash
cat writer-ack.log
```

**Terminal B**

Display the new primary’s rows and summary, then check the recovered old primary’s summary:

```bash
kubectl exec mysql-1 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" --table -e "SELECT seq, student_id FROM clo835.students ORDER BY seq; SELECT MAX(seq), COUNT(*) FROM clo835.students;"'
kubectl exec mysql-0 -n mysql-101753267 -c mysql -- sh -c 'mysql -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SELECT MAX(seq), COUNT(*) FROM clo835.students;"'
```
**Expected output:**

- Every acknowledged sequence number and student ID exists on mysql-1
- MAX(seq) is at least the last acknowledged sequence number
- The row count includes the five seed rows and all acknowledged writes
- mysql-0 catches up and shows the same MAX(seq) and COUNT(*) as mysql-1

Click here for [sample](evidence/05-2-data-verification.png).

Sequence gaps may result from unused AUTO_INCREMENT values. A committed write without a client reply may appear in the database without an acknowledgement. An in-flight write may not have committed; any missing acknowledged row indicates data loss.

## 6. Rebuild — only if needed

**Terminal A**

Keep writer stopped.

**Terminal B**

Archive the old log using an unused number. Skip this command if writer-ack.log does not exist. If prompted to overwrite, answer n and choose another number:

```bash
mv -i writer-ack.log writer-ack-1.log
```

Delete the cluster and all database data, then rebuild:

```bash
kind delete cluster --name kind
./bootstrap.sh
```

Expect three Ready MySQL Pods, three Bound PVCs and five seed rows on mysql-2. Check replication using section 1 before starting another rehearsal.
