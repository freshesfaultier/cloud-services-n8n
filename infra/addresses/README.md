# infra/addresses

Eine feste Floating IP für den Eingang des Clusters. Traefik bekommt sie als Adresse seines Load Balancers, und die Hostnamen der Dienste enthalten sie.

**Unsere Adresse: `10.32.6.31`**, angelegt am 07.12.2026. Hostnamen: `<dienst>.10-32-6-31.sslip.io`. Eingetragen in [`k8s/apps/traefik.yaml`](../../k8s/apps/traefik.yaml).

| Datei | Inhalt |
| --- | --- |
| `terraform.tf` | Terraform-Version, Provider und Backend |
| `main.tf` | die Floating IP und die Outputs |

## Warum ein eigener Ordner

- **Die Adresse soll jeden Neuaufbau überleben.** Läge sie in `infra/`, würde `terraform destroy` sie mit löschen. Der nächste Aufbau bekäme eine andere Adresse, und Hostnamen und Werte im Repo stimmten nicht mehr.
- **Eigener State im gemeinsamen Bucket.** Der State liegt im selben Bucket wie der von `infra/`, unter dem Schlüssel `addresses/terraform.tfstate`. So können alle in der Gruppe `plan` und `apply` ausführen. Anders als bei `bootstrap/`, dessen State lokal bleibt.
- **Schutz vor versehentlichem Löschen.** `prevent_destroy` lässt `terraform destroy` hier abbrechen.

## Anlegen

Einmal pro OpenStack-Projekt, nach dem Bucket aus [`bootstrap/`](../bootstrap/). Voraussetzungen wie für [`infra/`](../README.md#voraussetzungen): `clouds.yaml`, CA-Datei und die S3-Schlüssel im Terminal.

```
cd infra/addresses
terraform init
terraform plan
terraform apply
terraform output
```

`address` ist die Adresse, `sslip_suffix` die Endung für die Hostnamen.

## Wie der Load Balancer sie bekommt

Der Service von Traefik ist vom Typ `LoadBalancer`. Für ihn legt der OpenStack-Cloud-Controller einen Octavia-Load-Balancer an. Zwei Einträge sorgen dafür, dass er diese Adresse nimmt und behält:

- `spec.loadBalancerIP: <address>`: Der Cloud-Controller verwendet diese Floating IP, statt eine neue anzulegen.
- Annotation `loadbalancer.openstack.org/keep-floatingip: "true"`: Wird der Service gelöscht, bleibt die Floating IP stehen.

Argo CD liest nur Git, nicht den Terraform-State. Die Adresse steht deshalb als fester Wert im Repo.

## Eigenes Deployment in einem anderen Projekt

1. Mit eigenem Bucket initialisieren: `terraform init -backend-config="bucket=<name>"`
2. `terraform apply`, dann die eigene Adresse überall im Repo eintragen. Die Stellen findet `git grep` mit der alten Adresse, einmal mit Punkten und einmal mit Strichen (für die Hostnamen).

## Abbau

Im laufenden Semester nie, die Adresse soll Neuaufbauten überleben. Am Ende:

1. Zuerst `infra/` abbauen, siehe [Teardown](../README.md#teardown). Vorher den Service von Traefik löschen, damit die Adresse nicht mehr am Load Balancer hängt.
2. In `main.tf` `prevent_destroy` auf `false` setzen, dann `terraform destroy`.
