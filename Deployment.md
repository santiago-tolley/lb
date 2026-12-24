# Deployment and Local Run

**Status:** Proposed for the MVP
**Version:** 0.1

This document describes the demo deployment for the components and interfaces
defined in [Specification.md](./Specification.md),
[Interfaces.md](./Interfaces.md), and [DatabaseSchema.md](./DatabaseSchema.md).
The setup is not a production deployment.

## 1. Deployment topology

```text
Browser -> React UI -> ingress-nginx
                       |-- /api/v1/* -> Manager Service -> Manager pods
                       |-- /*         -> React static assets

Manager -> PostgreSQL
Manager -> Kubernetes API
Monitoring -> Kubernetes API
Monitoring -> load-balancer pods
Monitoring -> Manager internal health-report API
Ingress -> load-balancer Service -> load-balancer pods -> HTTP backends
```

All platform components run in namespace `lb-demo`. Load balancers are also
created in `lb-demo` for the MVP. PostgreSQL, the Manager, and Monitoring are
installed once per demo environment. Each load balancer has a Deployment,
ClusterIP Service, Ingress, and generation-specific ConfigMap.

## 2. Kubernetes prerequisites

- Kubernetes 1.30 or later.
- `kubectl`, `kind`, and `helm` for the local setup.
- ingress-nginx installed in namespace `ingress-nginx`.
- A default StorageClass only when PostgreSQL persistence is enabled.
- A cluster with at least 4 CPU cores and 8 GiB memory for the complete demo.
- At least 20 active load-balancer resources must fit within namespace quotas.

The demo does not require a public DNS provider or certificate authority.
For a local cluster, use `localhost`, `/etc/hosts`, or nip.io. nip.io only
resolves hostnames to the cluster Ingress address; it is not used for
authentication or TLS identity.

## 3. Local Kind cluster

Create the cluster:

```bash
kind create cluster --name lb-demo
kubectl create namespace lb-demo
```

Install ingress-nginx:

```bash
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update
helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx \
  --namespace ingress-nginx --create-namespace
```

Wait for readiness:

```bash
kubectl -n ingress-nginx rollout status deployment/ingress-nginx-controller
kubectl -n ingress-nginx get service ingress-nginx-controller
```

For a Kind cluster, map host ports 80 and 443 to the ingress-nginx controller
using the Kind configuration during cluster creation, or use port forwarding:

```bash
kubectl -n ingress-nginx port-forward service/ingress-nginx-controller \
  8080:80 8443:443
```

When port forwarding is used, the demo UI and API use local hostnames that
resolve to `127.0.0.1`.

## 4. Secrets and configuration

Create a Kubernetes Secret:

```bash
kubectl -n lb-demo create secret generic lb-demo-secrets \
  --from-literal=postgres-password='replace-for-local-use' \
  --from-literal=jwt-signing-key='replace-with-a-random-256-bit-key' \
  --from-literal=admin-password='replace-with-a-local-demo-password' \
  --from-literal=viewer-password='replace-with-a-local-demo-password'
```

The real deployment manifests must reference the Secret; they must not contain
literal key values. Demo passwords are used only to provision embedded
accounts and are never written to `users.password_hash` plaintext.

Manager environment variables:

| Variable | Example |
|---|---|
| `LB_DATABASE_URL` | `postgresql://lb_manager:<password>@postgres:5432/lb` |
| `LB_JWT_ISSUER` | `lb://embedded` |
| `LB_JWT_AUDIENCE` | `lb-demo-api` |
| `LB_JWT_SIGNING_KEY_FILE` | `/var/run/secrets/lb/jwt-signing-key` |
| `LB_PLATFORM_NAMESPACE` | `lb-demo` |
| `LB_RUN_MIGRATIONS` | `true` on one migration job, otherwise `false` |
| `LB_DEMO_MODE` | `true` |
| `LB_LISTEN_ADDR` | `:8080` |
| `LB_MONITORING_SERVICE_ACCOUNT` | `system:serviceaccount:lb-demo:lb-monitoring` |

The embedded demo accounts are provisioned as:

- `admin` / role `admin`
- `viewer` / role `viewer`

The user ID, issuer, subject, role, Argon2id hash, and active state are stored
in PostgreSQL. Password values come only from the Kubernetes Secret.

## 5. PostgreSQL

For local development, deploy PostgreSQL 16 as one StatefulSet or one local
container. The Manager requires a private TCP connection, a migration role,
and a runtime role.

The runtime database role may read and write application tables but must not
own migrations. The migration role owns schema changes and is used only by
the migration job.

Run migrations after the database is ready:

```bash
kubectl -n lb-demo apply -f deploy/kubernetes/postgres.yaml
kubectl -n lb-demo apply -f deploy/kubernetes/migration-job.yaml
kubectl -n lb-demo wait --for=condition=complete job/lb-migrations
```

The migration implementation uses forward SQL migrations and golang-migrate.
Fresh and upgraded databases must pass the schema integration tests.

Create a manual backup:

```bash
kubectl -n lb-demo exec postgres-0 -- \
  pg_dump -U lb_manager lb | gzip > lb-demo.sql.gz
```

Restore only into an isolated demo database:

```bash
gunzip -c lb-demo.sql.gz |
  kubectl -n lb-demo exec -i postgres-0 -- psql -U lb_manager lb
```

## 6. Workload resources

The Manager reconciles these Kubernetes resources:

| Resource | Name pattern |
|---|---|
| Load-balancer Deployment | `lb-<uuid>` |
| Load-balancer Service | `lb-<uuid>` |
| Load-balancer Ingress | `lb-<uuid>` |
| ConfigMap | `lb-<uuid>-config-<generation>` |

Labels:

```yaml
app.kubernetes.io/managed-by: lb-manager
lb.santiago.dev/load-balancer-id: "<uuid>"
lb.santiago.dev/generation: "<generation>"
```

The load-balancer pod resource requests and limits are:

- Request: `100m` CPU and `128Mi` memory.
- Limit: `200m` CPU and `256Mi` memory.
- One to three replicas.

The manager and Monitoring components use the limits documented in
Specification.md. The Manager and Monitoring Deployments may run two replicas
locally.

## 7. RBAC and network policy

The Manager ServiceAccount receives permission only for Deployments,
Services, Ingresses, ConfigMaps, and Pod reads in `lb-demo`.

The Monitoring ServiceAccount receives read-only Pod and Service discovery
permission and may call the load-balancer internal health port.

The internal health-report route accepts the projected ServiceAccount token
for `system:serviceaccount:lb-demo:lb-monitoring`. The public Ingress must not
route to the Manager internal health-report path.

NetworkPolicy boundaries:

- PostgreSQL accepts connections only from the Manager.
- Load-balancer pod internal health ports accept connections only from
  Monitoring.
- Load-balancer pods accept data-plane traffic from ingress-nginx and allow
  egress only to configured backend destinations and DNS.
- Backend SSRF checks remain enforced in application validation and egress
  policy.
- The React UI and Manager are served through the public Ingress.

## 8. Build and local run

Build and run components locally only after their implementation commands
exist:

```bash
# Manager
go run ./cmd/manager

# Load-balancer runtime
go run ./cmd/load-balancer

# Monitoring
go run ./cmd/monitoring

# React UI
cd web
npm ci
npm run dev
```

The local development UI may use `http://localhost:5173` and a same-origin
development proxy to `http://localhost:8080/api/v1`. Development cookies must
still be Secure in HTTPS deployment and must not be sent across parent domains.
Local HTTP can use a separate development-only cookie flag, but CSRF protection
must remain enabled.

The complete deployment is built with one container image per Go component and
one React static-assets image:

```bash
docker build -t lb-manager:local -f build/manager.Dockerfile .
docker build -t lb-runtime:local -f build/load-balancer.Dockerfile .
docker build -t lb-monitoring:local -f build/monitoring.Dockerfile .
docker build -t lb-web:local -f web/Dockerfile web
```

For Kind, load the images before deployment:

```bash
kind load docker-image lb-manager:local lb-runtime:local \
  lb-monitoring:local lb-web:local --name lb-demo
```

## 9. Deployment sequence

1. Create the namespace and secrets.
2. Deploy PostgreSQL and wait for readiness.
3. Run the migration Job.
4. Deploy ingress-nginx and configure the React and Manager routes.
5. Deploy the Manager with `LB_RUN_MIGRATIONS=false`.
6. Deploy Monitoring and apply RBAC and NetworkPolicies.
7. Deploy the React static-assets Service.
8. Wait for the `/healthz` and `/readyz` endpoints of platform components.
9. Log in with the admin demo account and create a test load balancer.

No Manager, Monitoring, or load-balancer pod may become ready while its
configuration, database connection, signing key, or required RBAC dependency
is unavailable.

## 10. Shutdown and cleanup

Delete the demo namespace to remove all platform and load-balancer resources:

```bash
kubectl delete namespace lb-demo
```

Delete the local cluster:

```bash
kind delete cluster --name lb-demo
```

Do not delete PostgreSQL data until a local backup has been reviewed or the
demo data is intentionally discarded.
