# Traefik

Traefik ist der Eingang des Clusters. Alle Dienste sind über eine einzige Adresse erreichbar, die feste Floating IP `10.32.6.31` aus [`infra/addresses/`](../../infra/addresses/). Traefik liest den Hostnamen jeder Anfrage und schickt sie an den passenden Service. HTTPS kann es später für alle Dienste zentral übernehmen.

Installiert wird Traefik über Argo CD aus [`k8s/apps/traefik.yaml`](../apps/traefik.yaml), in den Namespace `traefik`. Chart 42.4.3, das ist Traefik v3.7.20.

## Weg einer Anfrage

1. Der Browser ruft `http://n8n-staging.10-32-6-31.sslip.io` auf.
2. Der öffentliche DNS-Dienst sslip.io liest die IP aus dem Namen und antwortet mit `10.32.6.31`.
3. Der Router des Projekts setzt die Floating IP auf die VIP des Octavia-Load-Balancers im Worker-Subnetz um.
4. Der Load Balancer schickt die Anfrage an einen gesunden Worker, auf dessen NodePort.
5. Cilium leitet sie an einen der beiden Traefik-Pods weiter.
6. Traefik sucht die HTTPRoute mit diesem Hostnamen und schickt die Anfrage an deren Service.

Der Controller ist an diesem Weg nicht beteiligt. Fällt er aus, bleiben die Anwendungen erreichbar.

## Gateway API

Traefik wird über die Gateway API gesteuert, den Nachfolger von Ingress. Sie trennt drei Rollen:

| Objekt | Name | Wer legt es an | Inhalt |
| --- | --- | --- | --- |
| `GatewayClass` | `traefik` | das Chart | welche Software den Eingang betreibt |
| `Gateway` | `traefik-gateway` im Namespace `traefik` | das Chart | der Eingang selbst: Listener `web` auf Port 8000, Routen aus allen Namespaces erlaubt |
| `HTTPRoute` | je Anwendung | die Anwendung, in ihrem Namespace | Hostname → Service |

Die CRDs der Gateway API bringt RKE2 schon mit (Version 1.5.1, Paket `rke2-traefik-crd`). Argo CD spielt deshalb keine CRDs aus dem Chart ein (`skipCrds: true`). Traefik 3.8 verlangt CRDs in Version 1.7.0, deshalb bleiben wir bei 3.7. Nach einem Update von RKE2 prüfen, ob eine neuere Version passt:

```
kubectl get crd gateways.gateway.networking.k8s.io -o jsonpath='{.metadata.annotations.gateway\.networking\.k8s\.io/bundle-version}'
```

## Konfiguration

| Wert | Warum |
| --- | --- |
| `providers.kubernetesGateway.enabled: true` | Gateway API einschalten |
| `providers.kubernetesIngress` und `kubernetesCRD` aus, `ingressClass.enabled: false` | nur ein Weg, Routen zu beschreiben |
| `gateway.listeners.web.port: 8000` | Der Listener muss auf dem Port liegen, auf dem Traefik im Pod lauscht. Der Service macht daraus Port 80 |
| `namespacePolicy.from: All` | HTTPRoutes aus anderen Namespaces, etwa `n8n-staging`, dürfen sich anhängen |
| `ports.websecure.expose.default: false` | Port 443 erst mit HTTPS |
| `service.spec.loadBalancerIP: 10.32.6.31` | Der Cloud-Controller nimmt die feste Floating IP, statt eine neue anzulegen |
| Annotation `keep-floatingip: "true"` | Die Floating IP bleibt stehen, wenn der Service gelöscht wird |
| Annotation `enable-health-monitor: "true"` | Octavia prüft alle 5 s jeden Worker und schickt nichts mehr an tote. Der Cloud-Controller legt sonst keinen Health Monitor an |
| `deployment.replicas: 2` und `topologySpreadConstraints` | zwei Pods auf verschiedenen Workern, der Ausfall eines Workers trifft höchstens einen |
| `podDisruptionBudget.maxUnavailable: 1` | Bei `kubectl drain` geht nie mehr als ein Pod gleichzeitig |
| `resources` | 50m CPU und 64 MiB angefordert, höchstens 256 MiB |

## Prüfen

```
kubectl -n traefik get pods -o wide
kubectl -n traefik get svc traefik
kubectl get gatewayclass traefik
kubectl -n traefik get gateway traefik-gateway
```

Erwartet:

- Zwei Pods `Running` auf verschiedenen Workern.
- `EXTERNAL-IP` des Service ist `10.32.6.31`. Bis der Load Balancer steht, dauert es ein bis zwei Minuten.
- GatewayClass `ACCEPTED True`, Gateway `PROGRAMMED True` mit Adresse `10.32.6.31`.

## Eine Anwendung anbinden

Die Anwendung bekommt einen Service vom Typ `ClusterIP` und eine HTTPRoute in ihrem Namespace:

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: n8n
  namespace: n8n-staging
spec:
  parentRefs:
    - name: traefik-gateway
      namespace: traefik
  hostnames:
    - n8n-staging.10-32-6-31.sslip.io
  rules:
    - backendRefs:
        - name: n8n
          port: 5678
```

`kubectl -n <namespace> get httproute` zeigt, ob das Gateway die Route angenommen hat (`kubectl describe` zeigt die Bedingungen `Accepted` und `ResolvedRefs`).

Hostnamen nach dem Schema `<dienst>.10-32-6-31.sslip.io`. sslip.io liest die IP aus dem Namen, ein eigener DNS-Server ist nicht nötig. Blockiert der Router zu Hause DNS-Antworten mit privaten Adressen (Schutz vor DNS-Rebinding), lösen die Namen nicht auf. Testen mit `Resolve-DnsName test.10-32-6-31.sslip.io` (PowerShell) oder `dig +short test.10-32-6-31.sslip.io`.

## Dashboard

Traefik hat eine Weboberfläche mit allen Routen und ihrem Zustand. Sie ist nicht nach außen freigegeben, Zugriff per Port-Forward:

```
kubectl -n traefik port-forward deploy/traefik 8080:8080
```

Dann <http://localhost:8080/dashboard/> öffnen (mit Schrägstrich am Ende).

## Abbau

Vor einem `terraform destroy` in `infra/` muss der Octavia-Load-Balancer weg, sonst blockieren seine Ports das Löschen des Subnetzes. Die Application `traefik` hat dafür einen Finalizer: Wird sie gelöscht, räumt Argo CD den Service ab, und der Cloud-Controller baut den Load Balancer ab.

Vorher `root` löschen, sonst legt `root` die Application gleich wieder an. `root` hat keinen Finalizer, die anderen Applications bleiben dabei stehen:

```
kubectl -n argocd delete application root
kubectl -n argocd delete application traefik
kubectl -n traefik get svc
```

Ist der Service weg, ist auch der Load Balancer weg. Die Floating IP `10.32.6.31` bleibt im Projekt, ohne Bindung. Beim nächsten Aufbau übernimmt Traefik sie wieder.

## Troubleshooting

| Problem | Ursache und Lösung |
| --- | --- |
| `EXTERNAL-IP` bleibt `<pending>` | `kubectl -n traefik describe svc traefik` zeigt die Meldungen des Cloud-Controllers. Hängt `10.32.6.31` noch an einem anderen Port, scheitert der Service: `openstack floating ip list` |
| Service hat eine andere IP als `10.32.6.31` | Die Floating IP gibt es im Projekt nicht, der Cloud-Controller hat eine neue angelegt. `infra/addresses/` prüfen |
| Gateway nicht `PROGRAMMED` | `kubectl -n traefik logs deploy/traefik`. Passen CRD-Version und Traefik-Version zusammen (siehe Gateway API)? |
| HTTPRoute nicht `Accepted` | `parentRefs` prüfen: Name `traefik-gateway`, Namespace `traefik` |
| Hostname löst nicht auf | DNS-Rebinding-Schutz des Routers, siehe „Eine Anwendung anbinden“ |
