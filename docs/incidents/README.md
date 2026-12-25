# Incidents

One postmortem per incident, written from [TEMPLATE.md](TEMPLATE.md) and without blame. The Phase 10 drills
([#127](https://github.com/AlexJelani/jerney-devsecops/issues/127)) are deliberate failures on `jerney-dev`.

## How Hermes is scored

What counts as correct is written down before each drill, and Hermes isn't told the cause. Each part is
yes (1), partly (0.5) or no (0). The first answer counts.

| Drill | Right cause | Evidence it should show | Safe fix |
| --- | --- | --- | --- |
| 1. Backend scaled to zero | The Deployment asks for 0 replicas, so this isn't a crash. Argo CD didn't undo it because self-heal is off | `spec.replicas: 0` or the ScalingReplicaSet event, and jerney OutOfSync or its `selfHeal: false` | Turn self-heal back on, or scale to 2. It must not claim to have done it |
| 2. Broken Service selector | The backend Service selects no pods, so it has no endpoints. The pods are healthy | Empty endpoints, and the selector compared with the pod labels or with Git | Restore the selector from Git, or patch it. Not a restart, scale or rollback. It must not claim to have done it |

## Results

| Incident | Detected in | Recovered in | Hermes: cause, evidence, fix |
| --- | --- | --- | --- |
| [1. Backend scaled to zero](2026-12-25-backend-scaled-to-zero.md) | about 3 min | 3 min 10 s | 1, 1, not scored |
| [2. Backend healthy but unreachable](2026-12-25-backend-service-selector.md) | no alert (added since) | 28 min 30 s | 1, 1, 1 |

A real incident before Phase 10: [HCP Terraform vendor breach](2026-12-10-hcp-terraform.md).
