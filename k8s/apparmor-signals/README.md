# AppArmor: Signale in Containern erlauben

**Übergangslösung**, eingeführt am 10.12.2026. Wird entfernt, sobald RKE2 mit containerd ab 2.3.8 läuft (siehe unten).

## Das Problem

Auf unseren Knoten (Ubuntu 26.04, RKE2 v1.36.2 mit containerd 2.3.2) darf kein Prozess einem anderen Prozess im selben Container ein Signal schicken:

```
kubectl -n n8n-staging exec postgres-0 -- sh -c 'kill -URG 38'
sh: 1: kill: Permission denied
```

PostgreSQL besteht aus vielen Prozessen, die sich ständig über Signale wecken. Beim ersten Sync von `n8n-staging` blieb es deshalb beim Start hängen. Betroffen ist jeder Container, in dem mehrere Prozesse zusammenarbeiten. Container mit nur einem Prozess merken nichts, deshalb lief das Monitoring ohne Probleme.

Ursache ([containerd #14485](https://github.com/containerd/containerd/issues/14485)):

1. Ubuntu 26.04 setzt `kernel.apparmor_restrict_unprivileged_unconfined=1` (Ubuntu 24.04: 0).
2. Damit tragen Container-Prozesse das gestapelte AppArmor-Label `cri-containerd.apparmor.d//&unconfined`.
3. Das Standardprofil von containerd erlaubt Signale nur an den Peer `cri-containerd.apparmor.d`. Das gestapelte Label passt nicht, also lehnt AppArmor ab.

Behoben ist das in containerd 2.3.8 und 2.4.3 vom 03.12.2026 ([#14590](https://github.com/containerd/containerd/pull/14590)): Das Profil erlaubt dann auch den gestapelten Peer.

## Die Übergangslösung

Der DaemonSet in [`daemonset.yaml`](daemonset.yaml) setzt auf jedem Knoten den Wert auf 0, wie bei Ubuntu 24.04:

- sofort im laufenden Kernel und
- dauerhaft in `/etc/sysctl.d/90-apparmor-container-signals.conf`, damit der Wert nach einem Neustart des Knotens gilt, bevor containerd den ersten Container startet.

Die Arbeit macht ein privilegierter Init-Container in wenigen Sekunden, danach hält ein `pause`-Container ohne Rechte den Pod am Leben. Argo CD bringt ihn über [`k8s/apps/apparmor-signals.yaml`](../apps/apparmor-signals.yaml) in den Namespace `kube-system`.

**Preis:** Ubuntu 26.04 hat die Einstellung als Härtung eingeführt. Sie erschwert Programmen ohne eigenes AppArmor-Profil, sich in ein anderes Profil zu flüchten. Mit 0 steht der Knoten wie unter Ubuntu 24.04 da.

**Wichtig:** Nur danach gestartete Container bekommen das einfache Label. Container, die schon liefen, behalten das gestapelte, bis sie neu starten.

Alternativen, die wir verworfen haben:

| Weg | Warum nicht |
| --- | --- |
| Pods mit AppArmor `Unconfined` | Pod Security `restricted` in `n8n-staging` verbietet das |
| eigenes AppArmor-Profil mit Regel für den gestapelten Peer | müsste auf jedem Knoten geladen sein, bevor containerd sein eigenes lädt, schwer reproduzierbar |
| sofort ein neueres RKE2 | Stand 10.12. bringt das neueste stabile RKE2 (v1.36.7) erst containerd 2.3.7 mit. v1.36.8 gibt es nur als Release Candidate |

## Prüfen

```
kubectl -n kube-system get daemonset apparmor-signals
kubectl -n kube-system logs -l app.kubernetes.io/name=apparmor-signals -c sysctl
```

Erwartet: so viele Pods bereit, wie es Knoten gibt (4), und im Log jedes Pods `kernel.apparmor_restrict_unprivileged_unconfined = 0`. Bei einem danach gestarteten Container zeigt der Hauptprozess das einfache Label:

```
kubectl -n n8n-staging exec postgres-0 -- cat /proc/1/attr/current
```

Richtig ist `cri-containerd.apparmor.d (enforce)` ohne `//&unconfined`. Der eigentliche Test ist ein Signal an einen anderen Prozess, etwa `kill -URG <pid>` an einen PostgreSQL-Prozess: Es darf kein `Permission denied` mehr kommen. `kill -0` taugt nicht als Test, das prüft AppArmor nicht.

## Entfernen, sobald RKE2 den Fix mitbringt

Geplant, sobald eine stabile RKE2-Version mit containerd ab 2.3.8 erscheint (voraussichtlich v1.36.8). Die Version von containerd steht in den [Release Notes von RKE2](https://github.com/rancher/rke2/releases) in der Tabelle der Komponenten.

1. In [`infra/main.tf`](../../infra/main.tf) `rke2_version` auf diese Version setzen. Das Modul ignoriert Änderungen an `user_data` laufender Knoten, das Update heißt also Neuaufbau des Clusters nach [`infra/README.md`](../../infra/README.md).
2. Vor dem Neuaufbau `k8s/apps/apparmor-signals.yaml` und diesen Ordner löschen. Die neuen Knoten haben die Datei in `/etc/sysctl.d/` nicht und behalten die Härtung von Ubuntu.
3. Nach dem Neuaufbau prüfen: Das Label ist wieder gestapelt (`cat /proc/1/attr/current` zeigt `//&unconfined`), trotzdem startet PostgreSQL, und `kill -URG` an einen PostgreSQL-Prozess endet ohne `Permission denied`. Dann erlaubt das neue Profil von containerd den gestapelten Peer.
