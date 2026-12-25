# Argo CD applications for the jerney-dev cluster, rendered by terraform/cluster/argocd.tf
# (argocd-apps chart). IRSA role ARNs are filled in by Terraform at apply time; they carry the
# AWS account ID and so are never written to git. jerney itself is NOT here: it needs its image
# override and DB secret first (k8s/argocd/README.md, sections 4-5).
#
# The argocd-apps chart (2.x) needs a map keyed by app name, not a list. `namespace` is where the
# Application object lives, always argocd; `destination.namespace` is where the app is installed.
applications:
  kyverno:
    namespace: argocd
    project: default
    finalizers:
    - resources-finalizer.argocd.argoproj.io
    source:
      repoURL: https://kyverno.github.io/kyverno/
      chart: kyverno
      targetRevision: 3.9.2
      helm:
        parameters:
        - name: admissionController.rbac.serviceAccount.annotations.eks\.amazonaws\.com/role-arn
          value: ${kyverno_role_arn}
        - name: backgroundController.rbac.serviceAccount.annotations.eks\.amazonaws\.com/role-arn
          value: ${kyverno_role_arn}
    destination:
      server: https://kubernetes.default.svc
      namespace: kyverno
    syncPolicy:
      automated:
        prune: false
        selfHeal: true
      syncOptions:
      - CreateNamespace=true
      - ServerSideApply=true
  external-secrets:
    namespace: argocd
    project: default
    finalizers:
    - resources-finalizer.argocd.argoproj.io
    source:
      repoURL: https://charts.external-secrets.io
      chart: external-secrets
      targetRevision: 3.0.0
      helm:
        values: "installCRDs: true\nserviceAccount:\n  create: true\n  # Must match the IRSA trust in Terraform. Role annotation is set on the cluster.\n  name: external-secrets\nresources:\n  requests:\n\
          \    cpu: 20m\n    memory: 64Mi\n  limits:\n    memory: 128Mi\nwebhook:\n  resources:\n    requests:\n      cpu: 10m\n      memory: 32Mi\n    limits:\n      memory: 64Mi\ncertController:\n  resources:\n\
          \    requests:\n      cpu: 10m\n      memory: 32Mi\n    limits:\n      memory: 96Mi\n"
        parameters:
        - name: serviceAccount.annotations.eks\.amazonaws\.com/role-arn
          value: ${external_secrets_role_arn}
    destination:
      server: https://kubernetes.default.svc
      namespace: external-secrets
    syncPolicy:
      automated:
        prune: false
        selfHeal: true
      syncOptions:
      - CreateNamespace=true
      - ServerSideApply=true
  fluent-bit:
    namespace: argocd
    project: default
    finalizers:
    - resources-finalizer.argocd.argoproj.io
    source:
      repoURL: https://fluent.github.io/helm-charts
      chart: fluent-bit
      targetRevision: 0.59.1
      helm:
        values: "serviceAccount:\n  create: true\n  name: fluent-bit\nresources:\n  requests:\n    cpu: 20m\n    memory: 48Mi\n  limits:\n    memory: 128Mi\nconfig:\n  inputs: |\n    [INPUT]\n        Name\
          \              tail\n        Path              /var/log/containers/*.log\n        Exclude_Path      /var/log/containers/*_kube-system_*.log,/var/log/containers/*_logging_*.log\n        multiline.parser\
          \  docker, cri\n        Tag               kube.*\n        Mem_Buf_Limit     5MB\n  filters: |\n    [FILTER]\n        Name                kubernetes\n        Match               kube.*\n        Merge_Log\
          \           On\n        Keep_Log            Off\n  outputs: |\n    [OUTPUT]\n        Name                cloudwatch_logs\n        Match               kube.*\n        region              us-east-1\n\
          \        log_group_name      /jerney/jerney-dev/containers\n        log_stream_prefix   fb-\n        auto_create_group   false\n        log_retention_days  7\n"
        parameters:
        - name: serviceAccount.annotations.eks\.amazonaws\.com/role-arn
          value: ${fluent_bit_role_arn}
    destination:
      server: https://kubernetes.default.svc
      namespace: logging
    syncPolicy:
      automated:
        prune: false
        selfHeal: true
      syncOptions:
      - CreateNamespace=true
      - ServerSideApply=true
  monitoring:
    namespace: argocd
    project: default
    finalizers:
    - resources-finalizer.argocd.argoproj.io
    source:
      repoURL: https://prometheus-community.github.io/helm-charts
      chart: kube-prometheus-stack
      targetRevision: 96.9.1
      helm:
        values: "alertmanager:\n  enabled: true\n  alertmanagerSpec:\n    useExistingSecret: true\n    configSecret: alertmanager-telegram\n    replicas: 1\n    retention: 72h\n    resources:\n      requests:\n\
          \        cpu: 20m\n        memory: 48Mi\n      limits:\n        memory: 96Mi\nkubeEtcd:\n  enabled: false\nkubeControllerManager:\n  enabled: false\nkubeScheduler:\n  enabled: false\nkubeProxy:\n\
          \  enabled: false\nprometheus:\n  prometheusSpec:\n    retention: 3d\n    resources:\n      requests:\n        cpu: 200m\n        memory: 400Mi\n      limits:\n        memory: 600Mi\nprometheusOperator:\n\
          \  resources:\n    requests:\n      cpu: 100m\n      memory: 100Mi\n    limits:\n      memory: 200Mi\nkube-state-metrics:\n  resources:\n    requests:\n      cpu: 50m\n      memory: 64Mi\n    limits:\n\
          \      memory: 128Mi\nprometheus-node-exporter:\n  resources:\n    requests:\n      cpu: 50m\n      memory: 32Mi\n    limits:\n      memory: 64Mi\ngrafana:\n  persistence:\n    enabled: false\n\
          \  resources:\n    requests:\n      cpu: 100m\n      memory: 256Mi\n    limits:\n      memory: 512Mi\n"
    destination:
      server: https://kubernetes.default.svc
      namespace: monitoring
    syncPolicy:
      automated:
        prune: false
        selfHeal: true
      syncOptions:
      - CreateNamespace=true
      - ServerSideApply=true
  monitoring-extras:
    namespace: argocd
    project: default
    finalizers:
    - resources-finalizer.argocd.argoproj.io
    source:
      repoURL: https://github.com/AlexJelani/jerney-devsecops.git
      targetRevision: main
      path: k8s-monitoring
    destination:
      server: https://kubernetes.default.svc
    syncPolicy:
      automated:
        prune: false
        selfHeal: true
      syncOptions:
      - ServerSideApply=true
      - SkipDryRunOnMissingResource=true
      retry:
        limit: 10
        backoff:
          duration: 30s
          factor: 2
          maxDuration: 5m
  blackbox-exporter:
    namespace: argocd
    project: default
    finalizers:
    - resources-finalizer.argocd.argoproj.io
    source:
      repoURL: https://prometheus-community.github.io/helm-charts
      chart: prometheus-blackbox-exporter
      targetRevision: 12.1.1
      helm:
        values: "# Stable Service name for the Probe: blackbox-exporter.monitoring.svc:9115\nfullnameOverride: blackbox-exporter\nconfig:\n  modules:\n    http_2xx:\n      prober: http\n      timeout: 5s\n\
          \      http:\n        preferred_ip_protocol: ip4\n        valid_status_codes: [200]\n        follow_redirects: false\nresources:\n  requests:\n    cpu: 10m\n    memory: 32Mi\n  limits:\n    memory:\
          \ 64Mi\n"
    destination:
      server: https://kubernetes.default.svc
      namespace: monitoring
    syncPolicy:
      automated:
        prune: false
        selfHeal: true
      syncOptions:
      - CreateNamespace=true
      - ServerSideApply=true
