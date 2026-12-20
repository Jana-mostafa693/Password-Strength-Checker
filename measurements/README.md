# Measurements for the comparison table

One definition per measure, the same for every deployment model (VM, containers, Kubernetes, hybrid).
Repeat each timing at least 3 times and report the mean and the range.

| Measure | How | Tool |
|---|---|---|
| Time to start the service | seconds from the start command to the first HTTP 200 from `/ready` | `ready_time.sh` |
| Disk space used | VM: size of the virtual disk file on the host. Containers: image + volume. Kubernetes: image inside minikube + data | `collect_docker.sh`, `docker images`, `docker system df -v` |
| Memory used when idle | VM: `free -m` before and after starting the service. Containers: `docker stats --no-stream`. Kubernetes: `kubectl top pods` (needs `minikube addons enable metrics-server`) | `collect_docker.sh` |
| Behaviour when the application is stopped | kill the process, container or Pod; record whether the service went down, for how long, and whether the data is intact | `recovery_time.sh` |
| Effort to run four copies | count the commands and the minutes needed to serve four instances behind one address | by hand, write the steps down |

## Usage

```bash
# time to ready, containers (5 runs)
measurements/ready_time.sh \
  "docker compose --env-file docker/.env -f docker/docker-compose.yml down" \
  "docker compose --env-file docker/.env -f docker/docker-compose.yml up -d" \
  http://localhost:8000/ready 5

# time to ready, VM service restart
measurements/ready_time.sh "sudo systemctl stop passcheck" "sudo systemctl start passcheck" http://localhost/ready 5

# behaviour when the application is stopped
measurements/recovery_time.sh "docker kill passcheck-app" http://localhost:8000/ready
measurements/recovery_time.sh "sudo systemctl kill -s SIGKILL passcheck" http://localhost/ready

# disk and idle memory, containers
measurements/collect_docker.sh

# time to ready, Kubernetes (recreate the application, wait for the first 200 on the NodePort)
measurements/ready_time.sh \
  "kubectl delete -f k8s/20-webapp.yaml" \
  "kubectl apply -f k8s/20-webapp.yaml" \
  http://$(minikube ip):30080/ready 3

# behaviour when a Pod is deleted, Kubernetes (with 2 replicas the other Pod keeps answering)
measurements/recovery_time.sh "kubectl delete pod <pod-name>" http://$(minikube ip):30080/ready

# idle memory and disk, Kubernetes
kubectl top pods                          # needs: minikube addons enable metrics-server (wait a minute or two)
docker stats --no-stream minikube         # the cluster's own overhead (control plane) is part of the cost
docker exec minikube df -h /var           # disk used inside the minikube node
```

Notes
- Do not run two models at the same time: both Stage 1 and Stage 2 use port 8000 on the same machine.
- For the VM also record the full boot time (power on until `/ready` answers), because it is the fair comparison with
  the other models' start-up.
- After every kill test, check the data: `SELECT count(*) FROM stats;`.
