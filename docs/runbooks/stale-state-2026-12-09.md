# Stale HCP state in `jerney-cluster`: cleanup plan and incident record (2026-12-09)

Status: **plan only.** Nothing in HCP Terraform state or AWS was changed while writing this.
Region `us-east-1`. Workspace `jerney-cluster`, org `alexander-tech-inc`, code in `terraform/cluster`.

## 1. Situation

- The 8 Dec 03:49 (JST) destroy deleted the AWS resources, but its **state save errored**, so HCP still
  holds 67 entries. AWS was confirmed empty at the time.
- Refresh-only run `run-fKDoa143TapNMJGE` found 40 resources deleted outside Terraform, then failed in
  the EKS module with `Invalid index` at `.terraform/modules/eks/node_groups.tf:93`
  (`aws_security_group.node[0]`) and `main.tf:344` (`aws_security_group.cluster[0]`).
- Until the state is cleaned, **every plan or apply on this workspace fails**, so tomorrow's cluster
  cannot be created.

Caveats on what this plan knows:

- I had no HCP token, so I could not read the real state. The expected-address table below is derived
  from the code in `terraform/cluster` and the module sources at `eks v20.37.2` / `vpc v5.21.0` (the
  line numbers in the error match `eks v20.37.x`). **The live `terraform state list` is the source of
  truth**; step 1 captures it and the later steps work from that file, not from my table.
- The refresh run errored part way, so "40 deleted" may be a partial count. Do not assume the other 27
  entries still exist or are gone; check AWS (step 2).

## 2. What is in the state

Expected from the code (`terraform/cluster`, `module.vpc`, `module.eks`). Counts are approximate.

### 2a. Not AWS objects: always safe to drop from state

| Address (prefix) | Why safe |
| --- | --- |
| `data.terraform_remote_state.foundation` | Data source; re-read every run from `jerney-foundation`. |
| `data.aws_ssm_parameter.al2023_arm64` | Data source (public AMI parameter). |
| `module.eks.data.aws_partition.current`, `...aws_caller_identity.current`, `...aws_iam_session_context.current`, `...aws_iam_policy_document.*`, `...aws_eks_addon_version.*`, `...tls_certificate.*` | Data sources, recomputed on the next plan. |
| `module.eks.time_sleep.this[0]` | Local-only timer; no AWS object. |
| Any `random_*`, `tls_*`, `null_*` entries | None are declared in this repo's code; the modules use none with state that matters here. If `state list` shows any, they are local values and safe to drop. |
| Root outputs | Not removable with `state rm`; they are overwritten by the next apply. Ignore them. |

`module.eks.module.kms` is not in state: `create_kms_key = false`, so the module creates nothing for KMS.

### 2b. Certainly stale: AWS-side objects the refresh reported deleted

These are the managed resources (not data sources) that the refresh run listed as "deleted outside of
Terraform". Jay: use the run's list to confirm; the same objects are expected here:

- `module.vpc`: `aws_vpc.this[0]`, `aws_subnet.public[0..1]`, `aws_subnet.private[0..1]`,
  `aws_route_table.public[0]`, `aws_route_table.private[0]`, route table associations, routes,
  `aws_internet_gateway.this[0]`, `aws_eip.nat[0]`, `aws_nat_gateway.this[0]`,
  `aws_default_security_group.this[0]`, `aws_default_network_acl.this[0]`,
  `aws_default_route_table.default[0]`.
- `module.eks`: `aws_eks_cluster.this[0]`, `aws_security_group.cluster[0]`, `aws_security_group.node[0]`,
  their `aws_security_group_rule.*`, `aws_eks_access_entry.this[...]` (`jay`, `cluster_creator`),
  `aws_eks_access_policy_association.this[...]`, `aws_ec2_tag.cluster_primary_security_group[...]`,
  `aws_iam_role.this[0]`, `aws_iam_role.eks_auto[0]`, their `aws_iam_role_policy_attachment.*`,
  `aws_iam_policy.cluster_encryption[0]`.
- Root: `aws_instance.bastion`, `aws_security_group.bastion`, `aws_iam_role.bastion`,
  `aws_iam_role_policy_attachment.bastion_ssm`, `aws_iam_instance_profile.bastion`.

### 2c. Might still exist: check before removing from state

Removing an entry from state **orphans** the AWS object if it is still there (it keeps costing money or
blocks a re-create on a name clash). So check these first. All commands are read-only. Run them with
your `dev` SSO session (`aws sso login --profile dev`).

| Might exist because | Check |
| --- | --- |
| **CloudWatch log group `/aws/eks/jerney-dev/cluster`.** The cluster logs to it; AWS can recreate it after Terraform deletes it, and then Terraform would no longer own it. Most likely leftover. | `aws logs describe-log-groups --log-group-name-prefix /aws/eks/jerney-dev --region us-east-1 --profile dev --query 'logGroups[].logGroupName'` |
| **IAM roles / policies / instance profile.** Names use a prefix plus a random suffix, so a leftover is easy to miss. | Block A below. |
| **EKS cluster.** | `aws eks list-clusters --region us-east-1 --profile dev` (expect `[]`) |
| **NAT gateway and Elastic IP** (the costly ones: about $1.10/day for the NAT alone, and an unattached EIP bills too). | `aws ec2 describe-nat-gateways --region us-east-1 --profile dev --filter Name=state,Values=pending,available --query 'NatGateways[].NatGatewayId'` and `aws ec2 describe-addresses --region us-east-1 --profile dev --query 'Addresses[].[PublicIp,AllocationId,AssociationId]'` |
| **VPC, subnets, security groups.** | `aws ec2 describe-vpcs --region us-east-1 --profile dev --filters Name=cidr,Values=10.42.0.0/16 --query 'Vpcs[].VpcId'` and `aws ec2 describe-security-groups --region us-east-1 --profile dev --filters Name=tag:Workspace,Values=cluster --query 'SecurityGroups[].[GroupId,GroupName]'` |
| **Bastion instance and EKS Auto Mode nodes.** Auto Mode nodes are created by AWS, not Terraform, and can outlive it. | Block B below. |
| **Load balancers or ENIs** left by workloads or Auto Mode. | `aws elbv2 describe-load-balancers --region us-east-1 --profile dev --query 'LoadBalancers[].LoadBalancerName'` |
| **Catch-all by tag** (default tags put `Workspace=cluster` on everything this workspace made). | `aws resourcegroupstaggingapi get-resources --region us-east-1 --profile dev --tag-filters Key=Workspace,Values=cluster --query 'ResourceTagMappingList[].ResourceARN'` (expect `[]`) |

Block A (IAM; expect empty lists):

```bash
aws iam list-roles --profile dev --query "Roles[?starts_with(RoleName,'jerney-bastion-') || starts_with(RoleName,'jerney-dev-cluster-') || starts_with(RoleName,'jerney-dev-eks-auto-')].RoleName"
aws iam list-instance-profiles --profile dev --query "InstanceProfiles[?starts_with(InstanceProfileName,'jerney-bastion-')].InstanceProfileName"
aws iam list-policies --scope Local --profile dev --query "Policies[?starts_with(PolicyName,'jerney-dev-cluster-')].PolicyName"
```

Block B (EC2; expect empty):

```bash
aws ec2 describe-instances --region us-east-1 --profile dev \
  --filters Name=instance-state-name,Values=pending,running,stopping,stopped \
  --query 'Reservations[].Instances[].[InstanceId,InstanceType]'
```

The EKS secrets KMS key (and any "pending deletion" state) belongs to `jerney-foundation`, **not** this
workspace. It is not in `jerney-cluster` state and must be left alone. Optional sanity check that it is
healthy: `aws kms list-aliases --region us-east-1 --profile dev --query "Aliases[?contains(AliasName,'jerney')].AliasName"`.

Decision after the checks:

- Everything above is empty: go to step 3 (clean slate).
- Something still exists: do **not** `state rm` that entry. Jay decides whether to delete the object
  by hand (an AWS change, outside this plan) or keep it. A leftover log group is the likeliest case.
  Remove from state only entries whose objects are confirmed gone (see "Alternative: partial clean").

## 3. Commands for Jay (Mac, about 10 to 15 minutes)

Run from `terraform/cluster` in the repo checkout after `terraform login`. Nothing here touches AWS.

```bash
cd terraform/cluster
terraform init                         # attaches to the cloud backend; needs the HCP login

# 3.1 Backup + record what is there. Keep the backup OUTSIDE the repo (state can hold sensitive values).
terraform state pull > ~/jerney-cluster-state-backup-2026-12-09.json
terraform state list > ~/jerney-cluster-state-before.txt
wc -l ~/jerney-cluster-state-before.txt          # expect about 67 (data sources included)

# 3.2 Run the section 2c AWS checks. Continue only if they all come back empty.

# 3.3 Dry run. The array keeps addresses like module.eks.aws_eks_access_entry.this["jay"] intact:
#     no shell globbing, no quote stripping. Works in zsh and bash 3.2 (macOS default).
ADDR=()
while IFS= read -r a; do [ -n "$a" ] && ADDR+=("$a"); done < ~/jerney-cluster-state-before.txt
echo "${#ADDR[@]} addresses"
terraform state rm -dry-run "${ADDR[@]}"

# 3.4 Remove them. One command = one atomic state write (all or nothing).
terraform state rm "${ADDR[@]}"

# 3.5 Verify
terraform state list                   # expect no output
```

If you would rather remove in stages (data sources first, easier to eyeball), the same pattern works
with a filter. Safe order: data sources and timers, then IAM attachments, then the rest. Within one
`state rm` order does not matter.

```bash
# stage 1: non-AWS entries
terraform state list | grep -E '(^|\.)data\.|time_sleep|^(random|tls|null)_' > ~/stage1.txt
ADDR=(); while IFS= read -r a; do [ -n "$a" ] && ADDR+=("$a"); done < ~/stage1.txt
terraform state rm -dry-run "${ADDR[@]}" && terraform state rm "${ADDR[@]}"

# stage 2: everything else (only after the 2c checks are empty)
terraform state list > ~/stage2.txt
ADDR=(); while IFS= read -r a; do [ -n "$a" ] && ADDR+=("$a"); done < ~/stage2.txt
terraform state rm -dry-run "${ADDR[@]}" && terraform state rm "${ADDR[@]}"
```

Single address examples, quoted correctly (single quotes stop zsh treating `[` as a glob):

```bash
terraform state rm 'module.vpc.aws_subnet.private[0]'
terraform state rm 'module.eks.aws_eks_access_entry.this["jay"]'
terraform state rm 'module.eks.aws_security_group.cluster[0]'
terraform state rm 'module.eks.aws_security_group.node[0]'
```

### Alternative: partial clean (some objects still exist)

`state rm` only the entries confirmed gone (stage-style with a `grep` on the module or type), delete or
adopt the survivors on purpose, and re-run the refresh-only run. It will now get past the
`Invalid index` error because the security groups are no longer in state.

### Alternative: clean slate through HCP

If `state rm` misbehaves, a new workspace `jerney-cluster` with the same settings and variable
(`jay_iam_principal_arn`, plus the `TFC_AWS_*` environment variables) gives an empty state. It is more
setup and loses run history, so use only as the fallback.

### After cleanup

1. Trigger a normal plan with the `hcp-cluster-run` workflow (PR #32, once merged) or from the HCP UI.
   Expected plan: only **adds**, no changes, no destroys, for the full cluster. Read the plan before
   anything is applied.
2. Jay approves the apply, as always. Destroy at the end of the session (see section 5 below).

## 4. Why this happened and how to stop it (Phase 10 incident record)

**Incident:** stale Terraform state after a destroy; workspace unusable (INC 2026-12-08/09, `jerney-cluster`).

**Timeline (JST):**

| When | Event |
| --- | --- |
| 8 Dec 03:49 | Teardown destroy applied in HCP. AWS resources were deleted. The final state save errored. AWS was checked and found empty. |
| 9 Dec | Refresh-only run `run-fKDoa143TapNMJGE` (via `hcp-cluster-run`) reported 40 resources deleted outside Terraform, then failed with `Invalid index` in the EKS module. |
| 9 Dec (evening) | This analysis. No state or AWS changes made. |
| 10 Dec, before the 8:00 session | Jay runs section 3. |

**Detection:** found when the next session's run was attempted. Nothing alerted at the time of the destroy.
The HCP state still showed 67 resources after AWS was empty, which is the signal.

**Root cause:**

1. *Why the state is stale.* The destroy deleted the AWS objects, then the write of the new (empty)
   state to HCP errored. Terraform's state is the only record of what it owns, so HCP kept the
   pre-destroy picture. **The reason the save failed is not yet known**; I need the final lines of the
   8 Dec destroy run (Jay: paste the error from that run's page) to name it. Candidates, none confirmed:
   an HCP-side error, the run's credential or lock expiring mid-run, or the run being cancelled while
   saving. Update this section once known.
2. *Why refresh-only cannot repair it.* In a refresh-only plan, resources found missing are dropped
   from the planned state. The EKS module's locals still index `aws_security_group.node[0]` and
   `aws_security_group.cluster[0]` (`node_groups.tf:93`, `main.tf:344`) because the module is still
   configured to create them, and with the instances dropped the index fails. A normal plan would just
   propose re-creating them. So a refresh-only run on a fully-deleted EKS module is a dead end, and
   `state rm` is needed.

**Fix:** remove the dead entries from state (section 3) after confirming AWS is empty, then a normal
plan that only adds.

**Prevention ideas (not implemented; each is a separate PR for Jay to approve):**

1. **Verify after destroy.** Add a step to the teardown routine (and later a `hcp-cluster-destroy`
   workflow) that, after the destroy run finishes, reads the workspace's resource count through the
   HCP API and fails loudly if it is not 0. It also pulls the run status and flags "applied with state
   error". Catches this within minutes instead of the next morning.
2. **Run `terraform state list` as a morning pre-flight.** The `hcp-cluster-run` workflow can start every
   session with a plan, and the plan's first line ("N to add, M to destroy") immediately shows stale
   state. A plan that wants to *destroy* things on a "fresh" day is the cue to stop.
3. **Do not use refresh-only as the first recovery step.** The README teardown section should say: if a
   destroy's state save fails, check AWS is empty, then `state rm`, not refresh.
4. **`removed` blocks** (Terraform 1.7+) are a code-driven way to drop resources from state with
   `lifecycle { destroy = false }`, but they are a poor fit here: they require editing and merging
   code for a one-off state repair. Prefer `state rm` for this incident; consider `removed` only if a
   resource is being retired from the code on purpose.
5. **Keep a backup habit.** `terraform state pull` before any manual state surgery (step 3.1). HCP also
   keeps state versions, so a bad `state rm` can be rolled back from the workspace's States tab.

**Lessons for the skill library:** stale HCP state after a failed destroy save = confirm AWS empty, back
up, `state rm` everything (array pattern, not hand-typed addresses), then plan. Refresh-only fails with
`Invalid index` in `terraform-aws-modules/eks` when the security groups are gone.

## 5. Reminder

The cluster costs about $0.15 to $0.25 per hour while up. Destroy it at the end of the session, and
check that the workspace shows 0 resources afterwards.
