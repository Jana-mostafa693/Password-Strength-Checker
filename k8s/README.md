# Stage 3 - Kubernetes (minikube)

PassCheck on a local minikube cluster: the application as a **Deployment with 2 replicas** behind a **NodePort Service**
(port 30080), PostgreSQL as a one-replica Deployment with a persistent volume and an internal Service.

| File | Creates |
|---|---|
| `00-config.yaml` | ConfigMap `passcheck-config` (ENV_NAME, DB_HOST, DB_PORT, DB_NAME, DB_USER) |
| `10-postgres.yaml` | PVC `postgres-pvc`, Deployment `postgres-deployment`, Service `postgres-service` (internal) |
| `20-webapp.yaml` | Deployment `passcheck-deployment` (2 replicas, probes), Service `passcheck-service` (NodePort 30080) |

The database password is **not** in any file. It lives in the Secret `passcheck-secret`, created with `kubectl` (below).

## Run (from the project root, apply in this order: configuration first)

```bash
minikube start --driver=docker
kubectl get nodes                                   # STATUS Ready

docker build -t passcheck:1.0 -f docker/Dockerfile .   # only if the image does not exist yet
minikube image load passcheck:1.0                   # the cluster has its own Docker: give it the image

kubectl apply -f k8s/00-config.yaml
read -rs DB_PASS && kubectl create secret generic passcheck-secret --from-literal=DB_PASSWORD="$DB_PASS"; unset DB_PASS
kubectl create configmap postgres-init --from-file=init.sql=db/init.sql

kubectl apply -f k8s/10-postgres.yaml
kubectl apply -f k8s/20-webapp.yaml
kubectl get all
```

Open it: `curl -s $(minikube ip):30080/ready` (the `host` field is the Pod name).

## Self-healing and scaling

```bash
kubectl get pods
kubectl delete pod <one passcheck pod>              # a replacement appears
kubectl scale deployment passcheck-deployment --replicas=4
kubectl scale deployment passcheck-deployment --replicas=2
```

## Clean up

```bash
kubectl delete -f k8s/20-webapp.yaml -f k8s/10-postgres.yaml -f k8s/00-config.yaml
kubectl delete secret passcheck-secret && kubectl delete configmap postgres-init
```
(`10-postgres.yaml` also deletes the volume claim, so the data is removed.)

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `ErrImagePull` / `ImagePullBackOff` | the image is not inside minikube | `minikube image load passcheck:1.0` |
| Pods `0/1 Running` | `/ready` fails: database not up yet, or wrong password | `kubectl logs <pod>`, `kubectl describe pod <pod>` |
| `password authentication failed` | the Secret was changed after the database volume was created | delete `10-postgres.yaml` (removes the PVC), recreate the Secret, apply again |
| Service has no endpoints | label and selector differ | `kubectl describe service passcheck-service` |
| Pod `Pending` | not enough CPU or memory in the VM | stop other stacks, give the VM more RAM |
