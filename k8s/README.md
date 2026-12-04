# k8s

Deployment im Kubernetes-Cluster.

| Ordner                 | Inhalt                                              |
| ---------------------- | --------------------------------------------------- |
| [`bootstrap/`](bootstrap/) | was der Cluster von Anfang an mitbringt, wird per Terraform beim Bau installiert |
| [`argocd/`](argocd/)   | Argo CD, deployt die Anwendungen aus diesem Repo    |
