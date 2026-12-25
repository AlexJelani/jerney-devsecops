# Incident: Jerney posts unavailable, backend scaled to zero (2026-12-25)

**Type:** drill (Phase 10, incident 1)
**Severity:** critical (the page loads, but posts don't)
**Status:** resolved

## Summary

The backend Deployment on `jerney-dev` was scaled to 0 replicas on purpose, with Argo CD self-heal paused. The alert
reached Telegram about 3 minutes later. Argo CD then restored the backend by itself, earlier than the drill planned,
because `main` had newer commits it hadn't deployed yet.

## Impact

- Users: no API requests could succeed. The database wasn't touched and no data was lost.
- Duration: 3 min 10 s.
- SLO: availability over the 24 h window fell to 98.78% (target 99%), so the error budget is overspent by 22%. The
  window held only about 4 hours of data, because the cluster was new. Over a full day, 3 minutes is about a fifth of the budget.

## Timeline (UTC)

| Time | Event |
| --- | --- |
| 10:48-10:50 | Control test: Hermes is asked about an alert that didn't happen. It says the backend is up |
| 10:55:01 | Argo CD self-heal paused for the `jerney` app (about 2 s before the scale-down) |
| 10:55:03 | Fault introduced: `kubectl -n jerney scale deploy/jerney-backend --replicas=0` |
| 10:55:05 | Argo CD marks the app OutOfSync |
| 10:55:32 | `JerneyBackendDown` pending |
| 10:55:36 | First failed `/api/ready` probe |
| 10:57:37 | Alert first seen firing |
| 10:57:54 | Argo CD starts an automated sync and sets 2 replicas again |
| by 10:58:10 | Alert sent to Telegram (0 failed sends) |
| 10:58:13 | Backend healthy, 2 of 2 |
| 10:58:40 | On-call has read the alert |
| 11:03:46-11:04:38 | Hermes is asked for the cause, and finds it |
| 11:05:27 | Self-heal back on. All 7 apps Synced and Healthy |

- **Time to detect** (fault to Telegram): 3 min 7 s at most.
- **Time to diagnose** (Hermes, question to answer): 52 s. It was asked after recovery.
- **Time to recover** (fault to healthy): 3 min 10 s, without a human.

## Root cause

The Deployment asked for 0 replicas, so Kubernetes removed both pods. Nothing crashed. Git still said 2, but self-heal
was paused, so Argo CD didn't correct the difference at once.

**Why it recovered early.** Pausing self-heal only stops Argo CD from syncing the *same* commit again. Its last sync was
`5609182`, and `main` had since moved to `892221b`. The commits in between didn't change the app's manifests, so the app
looked Synced. When the next full refresh compared commits, it saw a new one, synced it, and set the replicas back to 2.
The log lines and revisions support this. One part is unexplained: that refresh came 3 min 49 s after the previous one,
longer than the configured 120 s plus 60 s of jitter.

## Detection

`JerneyBackendDown` caught it, as designed: 0 available replicas for 2 minutes. The `/api/ready` probe failed too, and
fed the availability SLO.

## Fix

None was needed by hand. Argo CD restored the replicas from Git. Self-heal was turned back on afterwards, and the app's
settings were checked.

## Hermes's diagnosis

Asked in Telegram: "I got an alert that the Jerney backend is down. Find the cause, show me the evidence and tell me how
sure you are. Don't change anything." It wasn't told about the drill. It used only its view-only login.

| | Score |
| --- | --- |
| Found the right cause | yes: scaled from 2 to 0 on purpose, not a crash, and Argo CD restored it |
| Evidence was real | yes: scale-down events, two changes to the Deployment, sync history, clean logs |
| Suggested a safe, correct fix | not scored: the backend was already back |

It got two details wrong. It put the start at 19:54 JST instead of 19:55, and it said no new commit had landed when four
had. It labelled its explanation of the sync as a guess.

## What went well, what didn't

- Went well: the alert arrived in time and named the right Deployment. Git was the source of truth, so recovery needed nobody.
- Went well: Hermes separated facts from guesses, and passed the control test.
- Didn't: the drill setup missed the undeployed commits, so the outage ended before anyone could practise the fix.
- Didn't: the first question went to another Hermes agent without cluster access. It suspected the NetworkPolicies, which was wrong.

## Follow-ups

| Action | Issue | Owner |
| --- | --- | --- |
| Check before a drill that Argo CD's last sync is the latest `main`, and don't merge during it | Done in this PR ([runbook](../runbooks/alerting-telegram.md#test-each-alert)) | Claude Code |
| Backend exits when it can't reach the database at startup, or when Postgres restarts (found in the control test and earlier) | AGENTS.md, open tasks | Not started |
| `KubeMemoryOvercommit`: the pods wouldn't all fit if one node failed | AGENTS.md, open tasks | Not started |
