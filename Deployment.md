# Deployment and Local Run

**Status:** Proposed for the MVP
**Version:** 0.1

This document describes the demo deployment for the components and interfaces
defined in [Specification.md](./Specification.md),
[Interfaces.md](./Interfaces.md), and [DatabaseSchema.md](./DatabaseSchema.md).
The setup is not a production deployment.

## 1. GitHub Pages suitability

GitHub Pages can host static files only. It is suitable for publishing this
project's documentation or a static UI preview, but it cannot run the Manager,
embedded login, PostgreSQL, Monitoring, Kubernetes reconciliation, or the
load-balancer workloads. The interactive demo requires a separate running
backend and Kubernetes cluster.

The current UI authentication contract uses same-origin, host-only,
`SameSite=Strict` cookies and CSRF protection. A GitHub Pages site calling an
API on another host is cross-origin and cannot use that same-origin contract
unchanged. Making it work would require a separately designed cross-origin
authentication and CORS model; do not work around it by putting bearer tokens
in browser storage or URLs. Therefore:

- GitHub Pages may publish the Markdown documentation and a non-authenticated
  static UI preview.
- The authenticated interactive demo must be served from the same origin as
  its Manager API, such as through F5 NGINX Ingress Controller in a demo
  cluster.
- Do not publish demo credentials, signing keys, database connection strings,
  or environment-specific secrets in the Pages build or repository.

## 2. Fully containerized local demo

The local demo runs the platform components, database, Ingress controller,
and load-balancer instances as containers. Use Kind to run Kubernetes nodes
inside Docker containers; deploy PostgreSQL, Manager, Monitoring, React UI,
F5 NGINX Ingress Controller, and generated load balancers as Kubernetes
workloads. This preserves the same Kubernetes reconciliation path as the demo
deployment, unlike a Docker Compose-only setup that would need to mock
Kubernetes.

The intended developer entry points are:

```bash
./scripts/demo-up.sh
./scripts/demo-status.sh
./scripts/demo-down.sh
```

The scripts are implementation deliverables, not present in this
specification-only repository yet. `demo-up.sh` must check Docker, Kind,
kubectl, Helm, and required resources;
create or reuse the `lb-demo` Kind cluster; build all images; load those
images into Kind; create local secrets from an ignored environment file or
interactive input; install F5 NGINX Ingress Controller; apply PostgreSQL and platform
manifests; run schema migrations; and wait for readiness. It must not print
secret values. The script must be idempotent and report actionable errors.

`demo-status.sh` reports the local cluster, platform pod readiness, and UI
URL. `demo-down.sh` removes the Kind cluster created for the demo and its
resources. It must clearly warn before deleting persistent PostgreSQL data and
must not remove unrelated Kind clusters.

The local demo configuration lives in an ignored `.env.local` file. A checked
in `.env.example` may contain variable names and safe placeholders only. The
UI/API endpoint is `http://localhost:8080`. Load-balancer endpoints use unique
hosts such as `http://<id>.lb.localhost:8080`. A local wildcard DNS resolver
must map `*.lb.localhost` to loopback; `localhost` alone cannot distinguish
separate load balancers. nip.io is optional and not required for local
operation.

## 3. Deployment topology

```text
Browser -> React UI -> F5 NGINX Ingress Controller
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

## 4. Kubernetes prerequisites

- Kubernetes 1.30 or later.
- `kubectl`, `kind`, and `helm` for the local setup.
- F5 NGINX Ingress Controller installed in namespace `nginx-ingress`.
- A default StorageClass only when PostgreSQL persistence is enabled.
- Local smoke profile: at least 4 CPU cores and 8 GiB memory, capped by
  ResourceQuota at 5 active load balancers with one replica each.
- Full demo profile: at least 16 CPU cores and 24 GiB memory to exercise the
  platform maximum of 20 load balancers and 3 replicas each.
- ResourceQuota limits aggregate pod CPU/memory requests and limits, in
  addition to the Manager's active-resource and replica validation.

The demo does not require a public DNS provider or certificate authority.
The Manager requires explicit `LB_PUBLIC_ADDRESS` and
`LB_PUBLIC_BASE_DOMAIN` configuration. It does not depend on an Ingress status
address, which is often absent in Kind. Use a wildcard local DNS mapping for
`*.lb.localhost` to loopback, or opt into nip.io with address `127.0.0.1`.
Every load balancer receives a unique host; `localhost` alone cannot
distinguish their Ingress rules.

## 5. Local Kind cluster

Create the cluster:

```bash
kind create cluster --name lb-demo
kubectl create namespace lb-demo
```

Install [F5 NGINX Ingress Controller using NGINX Open Source](https://docs.f5.com/nginx-ingress-controller/install/helm/open-source/).
Do not install the retired community
[Ingress NGINX project](https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/).
Pin and periodically update the chart version; at this specification revision
the example is chart `2.9.2` (controller `5.8.2`):

```bash
helm upgrade --install nginx-ingress \
  oci://ghcr.io/nginx/charts/nginx-ingress \
  --version 2.9.2 \
  --namespace nginx-ingress --create-namespace
```

Wait for readiness:

```bash
kubectl -n nginx-ingress get deployments
kubectl get ingressclass
kubectl -n nginx-ingress get service
kubectl wait --for=condition=Available deployment --all \
  --namespace nginx-ingress --timeout=120s
```

The controller must publish the standard IngressClass `nginx` and watch the
`lb-demo` namespace. Platform Ingress resources set
`spec.ingressClassName: nginx` and use only standard Kubernetes Ingress
features; do not enable arbitrary user-supplied NGINX snippet annotations.

For Kind, use the controller Service's HTTP port-forward for local access:

```bash
kubectl -n nginx-ingress get service
kubectl -n nginx-ingress port-forward service/<controller-service> 8080:80
```

Configure `LB_PUBLIC_ADDRESS=127.0.0.1`,
`LB_PUBLIC_BASE_DOMAIN=lb.localhost`, and local wildcard DNS for
`*.lb.localhost`. The demo exposes HTTP at `http://<id>.lb.localhost:8080`.

## 6. Secrets and configuration

Create a mode-0600 ignored `.env.local` file with the required secret values,
then create the Kubernetes Secret from that file. Use the variable names
expected by the manifests, including `POSTGRES_PASSWORD`, `JWT_SIGNING_KEY`,
`CSRF_SIGNING_KEY`, `ADMIN_PASSWORD`, and `VIEWER_PASSWORD`. Do not pass
secret values as `--from-literal` arguments, which can expose them in shell
history or process arguments:

```bash
chmod 600 .env.local
kubectl -n lb-demo create secret generic lb-demo-secrets \
  --from-env-file=.env.local
```

The real deployment manifests must reference the Secret; they must not contain
literal key values. Demo passwords are used only to provision embedded
accounts and are never written to `users.password_hash` plaintext.
`.env.local` is ignored by Git and must not be printed by helper scripts.

Manager environment variables:

| Variable | Example |
|---|---|
| `LB_DATABASE_URL` | `postgresql://lb_manager:<password>@postgres:5432/lb` |
| `LB_JWT_ISSUER` | `lb://embedded` |
| `LB_JWT_AUDIENCE` | `lb-demo-api` |
| `LB_JWT_SIGNING_KEY_FILE` | `/var/run/secrets/lb/jwt-signing-key` |
| `LB_CSRF_SIGNING_KEY_FILE` | `/var/run/secrets/lb/csrf-signing-key` |
| `LB_PLATFORM_NAMESPACE` | `lb-demo` |
| `LB_RUN_MIGRATIONS` | `true` on one migration job, otherwise `false` |
| `LB_DEMO_MODE` | `true` |
| `LB_LISTEN_ADDR` | `:8080` |
| `LB_MONITORING_SERVICE_ACCOUNT` | `system:serviceaccount:lb-demo:lb-monitoring` |
| `LB_PUBLIC_ADDRESS` | `127.0.0.1` for Kind |
| `LB_PUBLIC_BASE_DOMAIN` | `lb.localhost` for Kind |
| `LB_PUBLIC_PORT` | `8080` for local port-forward, `80` for external HTTP |
| `LB_ALLOWED_BACKEND_CIDRS` | Explicit operator-approved destination CIDRs |

The embedded demo accounts are provisioned as:

- `admin` / role `admin`
- `viewer` / role `viewer`

The user ID, issuer, subject, role, Argon2id hash, and active state are stored
in PostgreSQL. Password values come only from the Kubernetes Secret.

## 7. PostgreSQL

For local development, deploy PostgreSQL 16 as one StatefulSet or one local
container. The Kubernetes deployment uses a 5 GiB `ReadWriteOnce` PVC for the
PostgreSQL StatefulSet. The Manager requires a private TCP connection, a
migration role, and a runtime role.

The runtime database role may read and write application tables but must not
own migrations. The migration role owns schema changes and is used only by
the migration job. A separate `lb_backup` role has read-only access required
by `pg_dump`; a separate `lb_restore` role is used only for isolated restore
operations.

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
  pg_dump -U lb_backup lb | gzip | age -r "$AGE_RECIPIENT" > lb-demo.sql.gz.age
```

`AGE_RECIPIENT` is a public age recipient key; it is not secret. Store the
matching private identity separately and do not commit it. Restore only into
an isolated demo database:

```bash
age -d -i "$AGE_IDENTITY_FILE" lb-demo.sql.gz.age | gunzip |
  kubectl -n lb-demo exec -i postgres-0 -- psql -U lb_restore lb
```

## 8. Workload resources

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
lb.santiago.dev/desired-generation: "<generation>"
lb.santiago.dev/controller-epoch: "<leaseTransitions>"
```

The load-balancer pod resource requests and limits are:

- Request: `100m` CPU and `128Mi` memory.
- Limit: `200m` CPU and `256Mi` memory.
- One to three replicas.

The manager and Monitoring components use the limits documented in
Specification.md. The Manager and Monitoring Deployments may run two replicas
locally.

## 9. RBAC and network policy

The Manager ServiceAccount receives permission only for Deployments,
Services, Ingresses, ConfigMaps, and Pod reads in `lb-demo`. It also needs
get/create/update/patch permissions on the `lb-manager-leader` Lease in
`lb-demo` and cluster-scoped `create` permission for
`authentication.k8s.io/tokenreviews`. It must not be able to read TokenReview
objects or mutate resources outside `lb-demo`.

The Monitoring ServiceAccount receives read-only Pod and Service discovery
permission plus get/create/update/patch access to the `lb-monitoring-leader`
Lease. Only its elected leader probes and reports.

Monitoring receives a projected ServiceAccount token with audience
`lb-manager-internal` and a 10-minute expiration. The Manager validates it
with TokenReview using the same audience and exact ServiceAccount subject.

The internal health-report route accepts the projected ServiceAccount token
for `system:serviceaccount:lb-demo:lb-monitoring`. The public Ingress must not
route to the Manager internal health-report path.

NetworkPolicy boundaries:

- PostgreSQL accepts connections only from the Manager.
- Load-balancer pod internal health ports accept connections only from
  Monitoring.
- Load-balancer pods accept data-plane traffic only from the F5 NGINX
  controller and allow egress only to DNS and destinations accepted by the
  runtime's IP validation policy. Configure the controller to accept proxy
  request and response bodies up to 10 MiB, disable unbounded proxy body
  buffering, and set its request/response timeouts to at least 30 seconds.
- Standard NetworkPolicy rules cannot allow arbitrary DNS names. Use public
  destination CIDRs plus explicit, narrow operator-managed IP/namespace
  exceptions for demo backends. Reject prohibited addresses and revalidate
  resolved IPs on each dial; do not assume NetworkPolicy alone prevents SSRF.
- The React UI and Manager are served through the public Ingress.

## 10. Build and local run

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

## 11. Deployment sequence

1. Create the namespace and secrets.
2. Deploy PostgreSQL and wait for readiness.
3. Run the migration Job.
4. Deploy F5 NGINX Ingress Controller and configure the React and Manager routes.
5. Deploy the Manager with `LB_RUN_MIGRATIONS=false`.
6. Deploy Monitoring and apply RBAC and NetworkPolicies.
7. Deploy the React static-assets Service.
8. Wait for the `/healthz` and `/readyz` endpoints of platform components.
9. Log in with the admin demo account and create a test load balancer.

Manager readiness requires its database, signing key, and Kubernetes API
access. Monitoring readiness requires its Kubernetes API access and Manager
health-report endpoint. A load-balancer pod's readiness depends only on valid
versioned configuration and its ability to accept data-plane traffic; it does
not require a database or signing key.

## 12. Shutdown and cleanup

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
