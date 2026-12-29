# GCP Provider Support

## Purpose

Add a first-class Google Cloud provider to Swift Cloud using the same module,
provider, resource, component, and Pulumi YAML patterns as the existing cloud
providers. The reference workload is a Swift gRPC service on Cloud Run that
publishes to Pub/Sub, connects to Cloud SQL, and may run an observability
sidecar. The provider should cover the infrastructure categories exposed by the
AWS module wherever Google Cloud and the Pulumi GCP provider expose an honest
equivalent.

## Scope

- Export a `CloudGCP` SwiftPM product from the umbrella `Cloud` product.
- Configure the Pulumi GCP provider with a project and region through
  `GCPProject`.
- Support explicit Google API activation so one project can declare its API
  ownership once without duplicate service resources.
- Support service accounts, project IAM roles, service-account IAM roles, and
  service identities.
- Build and push Swift service images to Artifact Registry using the existing
  Swift build/Dockerfile pipeline and the Pulumi Docker Build provider.
- Deploy Cloud Run v2 services with:
  - HTTP/1 or h2c container ports;
  - service accounts and authenticated or public invocation;
  - minimum/maximum instance scaling and request concurrency;
  - request-only or always-allocated CPU;
  - prebuilt sidecars, startup/liveness probes, and startup ordering;
  - literal and Secret Manager environment values; and
  - Cloud SQL and Secret Manager volumes.
- Support Pub/Sub topics, IAM publisher grants, pull or authenticated push
  subscriptions, retry policy, dead-letter policy, ordering, filters, retained
  acknowledged messages, and pull-only exactly-once delivery.
- Support PostgreSQL and MySQL Cloud SQL instances and logical databases.
- Store Swift Cloud passphrases and stack snapshots in a project-owned Cloud
  Storage bucket by default.
- Support GCP-native resource linking that grants the runtime service account
  least-privilege access and injects stable environment metadata.
- Support Cloud Storage buckets, Secret Manager metadata, Cloud Scheduler HTTP
  jobs, VPCs, private service networking, and Memorystore for Redis.
- Extend Cloud SQL with private IP, regional availability, IAM database users,
  and read replicas.
- Support Cloud DNS and a managed global HTTPS load balancer with optional CDN
  caching in front of Cloud Run.
- Support Cloud Run jobs and worker pools, including VPC access, secrets,
  resource links, authenticated execution, and scheduled job execution.
- Support API Gateway deployments from OpenAPI or gRPC documents, including
  the API Gateway service identity and authenticated Cloud Run backends.
- Support Eventarc triggers and Cloud Tasks queues with destination IAM,
  delivery/retry controls, and queue-scoped enqueuer access.
- Support Firestore databases and composite indexes, plus Spanner instances,
  autoscaling, databases, initial schemas, database IAM, and resource links.
- Support VPC firewall rules and Cloud NAT.
- Support multi-origin Cloud CDN distributions backed by Cloud Run, Cloud
  Storage, or external internet endpoints.
- Support Pulumi invokes for existing GCP projects, networks, subnetworks, and
  Cloud DNS managed zones.
- Add focused Swift Testing coverage for generated Pulumi resource shapes and
  provider configuration, including a complete deployment-graph fixture.
- Document the GCP surface in the README using the same component-by-component
  descriptions and focused Swift examples as the AWS surface.

## Design boundaries

- GCP remains explicit. Provider-specific IAM, Cloud Run, Pub/Sub, and Cloud
  SQL semantics are not hidden behind provider-neutral protocols.
- API activation is explicit through `GCP.ProjectService`; components do not
  create duplicate owners for the same Google API. The same rule applies to
  every other project-scoped resource: service agents come from
  `GCP.ServiceIdentity.shared`, project role bindings from
  `GCP.ServiceAccount.projectRole`, and service-account role bindings from
  `GCP.ServiceAccount.serviceAccountRole`, so components never declare
  competing owners for one IAM binding or one service agent.
- The graph store owns each rendered Pulumi resource name. An ordinary
  declaration must have a unique name. Explicit shared resources and lookups
  reuse one owner and merge dependencies and protection atomically. Concurrent
  graph construction also preserves environment entries, outputs and build hooks.
- Project-scoped resources are shared by logical identity and provider project.
  Repeated declarations merge ordering and protection options, while API
  activation is always retained on destroy so one stack cannot disable a
  project-wide service used by another stack.
- Explicit `GCP.Provider` resource options control provider-owned project and
  default-region properties. A component-level location remains authoritative
  when the caller explicitly supplies one.
- Google Cloud names must match `[a-z]([-a-z0-9]*[a-z0-9])?`. Stages default to
  the current git branch, so `Context.gcpStage` prefixes stages that do not
  begin with a letter rather than emitting names Google rejects.
- Cloud Run owns `PORT` for the ingress container and rejects it on jobs and
  workers. Sidecars can specify their own `PORT`. Workloads validate reserved
  names after normalization. Sidecar dependencies must resolve to containers
  with startup probes and form an acyclic graph.
- Cloud Run limits CPU to 8 vCPUs across all containers in an instance.
  It validates memory per container and applies a 512 MiB instance
  minimum to always-allocated CPU, jobs, and workers. Worker pools support
  manual scaling, including zero, and preview CPU autoscaling with positive,
  ordered limits. Automatic pools use the BETA launch stage and the published
  Pulumi GCP 8.39.0 plugin to omit the conflicting manual count. Scope this
  version to automatic pools, including those with an explicit provider.
  Keep other GCP resources and lookups on 9.33.0 so manual zero still works.
- Serverless network endpoint groups must be co-located with their Cloud Run
  service, so the edge components read the service's own location instead of
  assuming the project default region.
- Cloud Run services placed behind an HTTPS load balancer or CDN must use
  `internalLoadBalancer` ingress. Edge components reject the default public
  ingress rather than exposing the generated `run.app` hostname as a path
  around the edge policy.
- GCP edge addresses are published as A records for every DNS provider. A
  `GCP.DNS` value references an existing Cloud DNS managed zone, while its
  general alias operation emits a CNAME for hostname targets.
- CDN path prefixes are normalized to `/*` rules and every Cloud Run origin uses
  its own region. Origins are identified by a digest of their path rather than
  their position. Certificate logical and physical names include the hostname
  digest, so a hostname change creates the new certificate before the old one,
  still referenced by the proxy, is deleted.
- API Gateway configurations are immutable. A stable `apiConfigIdPrefix`
  leaves room for the provider's unique suffix, so every replacement receives
  a new ID and repoints the gateway. This also covers resolved document and
  service-account changes that retain the same Swift Output interpolation
  tokens. Migrating from explicit config IDs replaces the config once.
- Container images write their Dockerfile and a Dockerfile-specific ignore file
  for every command, because docker-build validates the file during previews,
  and opt out of image builds during previews. The ignore file admits only the
  build products the Dockerfile copies, which overrides a project
  `.dockerignore` that excludes `.build` and keeps `.cloud` state out of the
  context hash. Deployments still build the release binary, once per target,
  before Pulumi builds and pushes the image.
- Cloud Run secret and literal environment names must be unique after
  normalization so the generated service, job, worker pool, or sidecar never
  contains duplicate environment-variable entries or a winner chosen by hash
  order. Literal text is escaped for Pulumi YAML except for `${...}` references
  to declared resources and variables.
- GCP linking is provider-specific because Google IAM grants roles on projects
  and individual resources rather than accepting AWS-style inline policies.
  Binding metadata is shared across providers. AWS policy links and GCP grants
  have separate Swift protocols. Native links return their concrete IAM grants and add them as workload
  dependencies so Cloud Run cannot race the authorization it needs at startup,
  except for a consumer that the linked resource itself delivers to, such as a
  queue's target service. Link environment values for such resources are built
  without referring to the resource, so neither edge forms a cycle.
- Project-level grants for a linked resource are created in that resource's
  project. Derived IAM grants and shared service agents take only the provider
  from their source resource, never `protect` or `dependsOn`.
- Provider-facing physical names apply each resource's length limit after all
  stage and component suffixes are included; Memorystore uses 40 characters and
  Compute resources use 63.
- Firestore creates a stage-scoped named database by default. The project-global
  `(default)` database remains available only through an explicit `databaseID`.
  Firestore links grant the workload access to the selected database through
  a database-specific condition on its project IAM member.
- Infrastructure-managed Pub/Sub subscriptions never expire unless callers opt
  into an inactivity duration. All protobuf duration strings preserve
  fractional seconds with the canonical 3, 6, or 9 digits, rounding
  floating-point representation residue to the nearest nanosecond rather than
  trapping.
- Subscription retry backoff is capped at 600 seconds. Dead-letter policies
  create the Pub/Sub service-agent publisher and subscriber grants required for
  forwarding to work.
- Eventarc custom transport topics are accepted only for Pub/Sub
  `messagePublished` triggers. These triggers use the default JSON format
  because Eventarc rejects an explicit content type, even `application/json`.
- Scheduler, Eventarc, Cloud Tasks and API Gateway wait for the corresponding
  destination IAM grants. Project-wide API activation and IAM changes can
  still take time to propagate after the operation succeeds.
- Cloud CDN policies include an explicit signed-URL cache age so the Pulumi
  provider accepts the policy block.
- Artifact Registry authentication uses Docker's configured credential store.
  Operators run `gcloud auth configure-docker REGION-docker.pkg.dev` before a
  deployment that pushes an image.
- API Gateway is document-driven on GCP. It accepts OpenAPI or gRPC service
  configuration rather than copying the AWS route-builder API.
- API Gateway text documents use Pulumi's `fn::toBase64` intrinsic so Output
  interpolation resolves before encoding.
- Cloud Tasks owns queue policy and target authentication. Applications
  create each task and payload. Cloud Run targets override the scheme, host,
  and port while retaining the path and query. Authenticated queues grant
  producers enqueue access on the queue and actAs on the dispatcher account.
- Firestore and Spanner cover the document and globally distributed relational
  data categories, but intentionally expose their native schemas rather than
  imitating DynamoDB or DSQL types.
- Spanner display names and processing-unit increments are validated against
  their API contracts before generation.
- Cloud SQL validates viable public/private connectivity, regional backup
  requirements, engine-specific binary logging, and engine family from
  `databaseVersion`. IAM database users are created only when IAM
  authentication is enabled, and provider-generated instance names permit
  replacement after Google's deleted-name retention window.
- Cloud SQL links condition the connector and, when enabled, IAM login roles
  on each instance's full resource name in its own project. Primary and
  replica instances receive separate grants. The database user belongs to
  the primary. Explicit project-wide grants remain independent.
- Cloud SQL explicitly defaults to Enterprise edition for the custom default
  tier, including on PostgreSQL 16 and later. Callers can select Enterprise
  Plus with a compatible predefined tier; replicas use the selected edition.
  IAM user creation preserves full service-account emails for MySQL and omits
  `.gserviceaccount.com` only for PostgreSQL.
- Cloud SQL applies an explicit SSL mode to the primary and replicas when
  requested. Memorystore TLS is opt-in. TLS links include a `rediss` URL with
  the assigned port and all server CA records as JSON for certificate rotation.
- HTTPS load balancers omit `timeoutSec` on serverless NEG backends because
  Google rejects configuring that timeout.
- VPC-dependent Cloud SQL, replicas, Redis, and Cloud NAT follow their private
  service connection and subnet region. Firewall ingress requires a source and
  emits only the current `logConfig` shape.
- Cloud Run can retain a Direct VPC egress address after a workload has been
  deleted. A failed subnet deletion stays in the checkpoint. Running `remove`
  again after Google releases the address finishes the teardown.
- Redis and Eventarc omit unsupported provider properties. Storage Eventarc
  triggers grant the Storage service agent Pub/Sub publishing access.
- The provider does not create secret payload versions or encode
  application-specific Pulumi policy. Those require explicit secret-input and
  policy contracts.
- Secret Manager support owns metadata and IAM only. Secret payloads and
  password-based database users require an explicit secret-input contract that
  Swift Cloud does not currently expose. Cloud SQL supports passwordless IAM
  service-account users instead.
- The GCS home uses Google's Storage SDK and ADC through lazily created, shared
  data/control clients. Callers can supply `ClientOptions` or protocol clients.
  Existing bucket names, object paths and JSON payloads remain compatible.
- Application buckets preserve the service's soft delete default unless the
  caller explicitly sets a retention duration. Zero disables retention of new
  deletions. Other durations must be 7 to 90 days in whole seconds.
- Home reads fail closed: only a provider-confirmed missing item may create a
  new passphrase or start from absent state. GCS bootstrap tolerates a verified
  concurrent bucket-create winner, and authentication, authorization,
  transport, checksum, decoding, and cancellation failures propagate. An
  unstructured 404 on the initial media request requires a typed NOT_FOUND
  from the metadata API for the same object. Body failures never initialize
  state. Passphrases use generation-match zero and read back a
  concurrent winner. Stack snapshot writes retain the existing unconditional
  contract; this transport change does not add distributed locking.
- Each stage has its own Pulumi project directory and explicit stack selection.
  Pulumi resources read with `get` can omit their creation and modification
  timestamps. Stack exports preserve these missing values as nil.
  Commands that consume shared build artifacts serialize within one checkout.
  Cancel addresses the stage in the local backend while a deployment is running.
- Deploy, refresh and remove publish Pulumi checkpoints, including partial
  updates after a failure. A local pending marker preserves unpublished work.
  A subsequent mutation retries publication when the Home still matches the
  recorded base. Conflicting updates require reconciliation. Build, preview,
  outputs and cancel do not publish state. CLI failures exit unsuccessfully.
- Built-in providers declare which settings are secret. Named credentials use
  references to encrypted stack configuration. Cloudflare Home checks the HTTP
  status of KV writes. Public Lambda URL invocation grants are URL-scoped.
- Pulumi inherits the caller's `PATH`, allowing Docker credential helpers from
  Homebrew and Google Cloud SDK installations to remain discoverable.
- There is no native Swift runtime for Cloud Run functions. Swift functions
  should be deployed as containerized Cloud Run services or jobs, so a
  `GCP.Function` facade would misrepresent the deployment model.
- Google Cloud supports Rapid Bucket, but Pulumi GCP `Bucket` does not expose
  the placement fields required to configure it. Express/Rapid bucket parity is
  deferred until those fields exist in the provider schema.
- Cloud Storage CDN origins require `publicReadAccess: true` with the current
  backend-bucket design. Private signed-origin access is a separate contract.
- No live GCP deployment is part of local validation because it would mutate a
  user's cloud project and incur cost.

## Dependency versions

- Swift 6.3 or later and macOS 26 or later are required; mise uses the repository's
  pinned development toolchain.
- Pulumi GCP provider `9.33.0`, verified as the latest GitHub release on
  2026-08-05.
- Pulumi Docker Build provider `0.0.22`, verified as the latest GitHub release
  on 2026-08-05.
- Google SDK packages start at `0.4.0`; the optional PubSub runtime uses the
  separately distributed `pvzig/google-cloud-swift` package starting at `0.1.0`.

## Runtime integration

`CloudSDK` stays dependency-free. It exposes validated resource bindings and an
explicit `ResourceEnvironment` snapshot for checked startup configuration.
Build and deploy write resource accessors as a consumer-owned build input.
A SwiftPM build tool plugin compiles them into CloudSDK for local and remote
package dependencies. Invalid or colliding generated identifiers are reported
before compilation, and names beginning with a digit gain an underscore.
Subscription and secret links include canonical IDs and the resource project.
Topic/queue IDs and cycle-avoiding dependency rules remain authoritative.

Optional `PubSubRuntime`, `StorageRuntime`, `TasksRuntime`, `SecretsRuntime`, and
`RunRuntime` products adapt bindings to caller-owned clients using only public
SDK APIs. They preserve native requests, response models, deadlines, payloads,
preconditions, task IDs, secret versions and client lifecycle. PubSub builders
retain their original connection/shutdown ownership. Runtime requests never
create a second infrastructure or IAM owner.

The standalone `gcp` executable lists Cloud Run services, reads job conditions,
and explicitly starts job executions with optional polling and terminal task
counts/conditions. Service listing follows all pages and rejects unreachable
regions rather than presenting partial inventory. It uses ADC and an
optional quota project without preparing a Pulumi stack. Cancellation of a local
wait does not cancel a remote execution. Uncertain starts are not replayed by
the command. Other operational surfaces remain available through injected SDK
clients rather than a generic deployment escape hatch.

## AWS-to-GCP coverage

| AWS category | GCP implementation | Status |
| --- | --- | --- |
| WebServer, Cluster, AutoScaling | CloudRunService, CloudRunWorkerPool | Service autoscaling, manual worker scaling and preview worker CPU autoscaling |
| Function, Cron | CloudRunJob, SchedulerJob | Container equivalent; native functions are a platform gap |
| APIGateway | APIGateway | Covered with OpenAPI/gRPC configuration |
| Queue | TaskQueue | Covered with GCP-native HTTP dispatch semantics |
| Topic and event sources | Topic, Subscription, EventarcTrigger | Covered |
| DynamoDB, DSQL | FirestoreDatabase, Spanner.Instance/Database | Covered with GCP-native schemas |
| SQLDatabase | SQLDatabase | Covered |
| Cache | Cache | Covered for Redis |
| Bucket | Bucket | Covered |
| CDN | CDN, HTTPSLoadBalancer | Covered for Cloud Run, Storage, and external origins |
| VPC, SecurityGroup, NAT | VPC, FirewallRule, NATGateway | Covered |
| ExpressBucket | Rapid Bucket | Pulumi provider surface gap |
| Resource lookups | Project, network, subnetwork, DNS invokes | Covered |

## Validation

Format touched Swift files with the configured formatter. Run the full SwiftPM
suite for provider, runtime, Home, or shared infrastructure changes. SDK adapters
use protocol mocks; Home coverage distinguishes initial absence from body,
checksum, decode, permission, and cancellation failures and exercises creation
races. Binding tests cover canonical resource projects and dependency cycles.

Check generated Pulumi resource shapes against the pinned provider schema when
adding resource properties. Schema validation and mocked SDK calls do not prove
live Google API behavior. Validate the standalone operations command with help
and argument parsing before making explicitly requested cloud calls.

Build deployment binaries with `--build-system native` because the generated
Dockerfiles consume `.build/<triple>/release`. Finish with `git diff --check`.
No live cloud operation is required by the local test suite.

To check the real Storage SDK's missing-object behavior, use ADC with access
to an existing Swift Cloud home and run the following read-only test.

```sh
SWIFT_CLOUD_GCP_TEST_PROJECT=YOUR_PROJECT_ID swift test --filter liveMissingHomeObject
```

The test verifies bucket ownership and reads a random absent object. It
does not bootstrap a bucket or create a passphrase.

For a deployed HTTPS load balancer or CDN, run the [live certificate
check](README.md#verify-a-managed-https-certificate) with a public hostname.
Certificate creation alone does not establish that clients can reach the
intended forwarding rule and verify the newly issued certificate.

## Status

The GCP implementation covers the existing AWS infrastructure categories where
Google Cloud and Pulumi expose a real equivalent. Native Swift functions and
Rapid Bucket remain documented platform/provider boundaries. A live GCP preview
or deployment remains an operator-owned validation step.
