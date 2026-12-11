# TP Checkov — guide simple pour comprendre et presenter

## Le but en une phrase

« Je verifie les fichiers qui decrivent mon infrastructure avant de creer cette infrastructure, pour eviter de publier des donnees ou d'ouvrir des acces dangereux. »

IaC signifie Infrastructure as Code : au lieu de configurer le Cloud a la main, on decrit ses ressources dans des fichiers. Terraform lit ces fichiers pour gerer les ressources. Checkov les lit pour chercher des mauvaises configurations. Checkov ne cree pas de ressources.

Ce TP reste un exercice statique : aucun compte GCP, aucune facturation et aucun `terraform apply`. Une validation statique ne prouve pas qu'un deploiement reel fonctionnera : les API GCP, les droits et les contraintes de l'environnement restent a verifier avant tout deploiement.

## 1. Isoler le travail

Branche : `feature/iac-cloud-infra`.

Elle reprend les corrections SCA et Docker deja realisees, qui se trouvent encore dans des PR ouvertes. Cela permet d'auditer l'image durcie utilisee par la CI. Aucune PR precedente n'a ete fusionnee automatiquement.

A l'oral : « J'utilise une branche pour proposer mes changements sans modifier directement la branche principale. Une Pull Request permet de relire le code et de lancer les controles. »

## 2. Decrire une infrastructure volontairement vulnerable

Fichier : `infra/main.tf`. Premier commit : `a67169e`.

- `terraform` declare les versions requises et le fournisseur Google.
- `provider "google"` indique le projet et la region ; cela ne cree pas de compte Cloud.
- `resource` decrit un element a gerer : stockage, pare-feu, base, etc.
- Un bucket GCS stocke des fichiers. `allUsers` permet un acces anonyme ; ici le role permettait de lire les objets.
- Le pare-feu autorisait SSH sur le port 22 depuis `0.0.0.0/0`, c'est-a-dire toutes les adresses IPv4.
- La base disposait d'une IP publique, autorisait toutes les adresses et n'imposait pas TLS. Les sauvegardes etaient desactivees.

A l'oral : « J'ai introduit des erreurs connues pour verifier que le scanner les detecte reellement. Je n'ai jamais deploye cette version. »

## 3. Automatiser Checkov

Fichier : `.github/workflows/checkov.yml`.

| Element | Explication simple |
| --- | --- |
| `on: pull_request` vers `main` | Lance le controle quand une PR est ouverte ou mise a jour. |
| `on: push` vers `main` | Relance le controle apres un changement de la branche principale. |
| `workflow_dispatch` | Permet aussi un lancement manuel. |
| `contents: read` | Autorise la lecture du code. |
| `security-events: write` | Autorise l'envoi du rapport de securite a GitHub. |
| `runs-on: ubuntu-latest` | Execute le travail sur une machine temporaire GitHub. |
| `actions/checkout` | Recupere le code sur cette machine. |
| `framework: terraform,dockerfile` | Cherche des erreurs Terraform et Docker. |
| `soft_fail: false` | Une regle en echec fait echouer le job. |
| `output_format: cli,sarif` | Produit des logs lisibles et un rapport pour GitHub Security. |
| `if: always()` et test de presence du rapport | Publie le rapport disponible meme si le scan a echoue. |
| Artefact conserve 30 jours | Permet de telecharger le SARIF depuis le run. |

Les actions sont figees sur des identifiants de commits. Checkov utilise la version 3.4.14, identique au test local.

Perimetre Docker : `Dockerfile.hardened`, celui construit par la CI. Les autres Dockerfiles sont des exemples historiques explicitement exclus par `skip_path`. Cette selection est identique avant et apres correction ; le vert n'est pas obtenu en retirant Terraform ou Docker du scan.

Un job rouge ne bloque pas automatiquement une fusion dans tous les depots : il faut une protection de branche. Sur ce depot, les controles Checkov et les deux controles Trivy sont obligatoires pour `main`.

## 4. Lire l'echec initial

PR : https://github.com/thesnake94/python-insecure-app/pull/3

Execution rouge : https://github.com/thesnake94/python-insecure-app/actions/runs/48794089282

Resultat : **22 controles Terraform en echec et 1 controle Docker en echec**. Un meme risque peut correspondre a plusieurs controles ; ce nombre ne signifie pas 23 attaques differentes.

| Regle | Probleme detecte |
| --- | --- |
| `CKV_GCP_28` | Bucket accessible publiquement. |
| `CKV_GCP_29` | Gestion uniforme des droits du bucket desactivee. |
| `CKV_GCP_78` | Versions des objets non conservees. |
| `CKV_GCP_114` | Interdiction de l'acces public non activee. |
| `CKV_GCP_2` | SSH ouvert a Internet. |
| `CKV_GCP_60` | IP publique sur la base. |
| `CKV_GCP_6` | TLS non obligatoire. |
| `CKV_GCP_11` | Base ouverte a toutes les adresses. |
| `CKV_GCP_14` | Sauvegardes desactivees. |
| `CKV_DOCKER_2` | Absence de HEALTHCHECK dans l'image finale. |

D'autres controles portent sur les journaux PostgreSQL et la version majeure.

A l'oral : « Le rouge est le resultat attendu de mon premier test : il prouve que le scanner repere les configurations dangereuses. Je lis l'identifiant de la regle et la ressource concernee pour savoir quoi corriger. »

## 5. Corriger le stockage

- Suppression de `allUsers`.
- Compte de service dedie : une identite technique pour l'application.
- Role `storage.objectViewer` : lecture uniquement, pas administration du stockage. Il faudra adapter les droits si l'application doit effectivement ecrire des fichiers.
- `uniform_bucket_level_access = true` : les autorisations sont gerees de facon uniforme avec IAM, sans droits individuels concurrents sur les objets.
- `public_access_prevention = "enforced"` : interdit les acces publics.
- `versioning` : conserve les anciennes versions des objets. Ce n'est pas une sauvegarde immuable ni une garantie contre tout ransomware.
- `force_destroy = false` : evite de supprimer automatiquement le contenu avec le bucket.

A l'oral : « Le stockage est prive. Seule l'identite technique choisie peut lire les objets. Je conserve aussi les anciennes versions. »

## 6. Corriger le reseau et la base

- VPC dedie : reseau prive de l'application.
- Plage privee et connexion Private Service Access pour relier Cloud SQL au VPC.
- SSH autorise seulement depuis `35.235.240.0/20`, la plage IAP. L'authentification et les droits IAP resteraient a configurer dans un vrai deploiement.
- `target_tags` limite les machines auxquelles la regle SSH s'applique.
- `ipv4_enabled = false` retire l'IP publique de la base.
- `private_network` relie la base au reseau prive.
- Suppression du bloc autorisant tout Internet.
- `require_ssl = true` impose TLS ; la configuration des clients resterait a verifier.
- Sauvegardes et restauration a un instant donne activees.
- `deletion_protection = true` protege contre une suppression accidentelle.
- Drapeaux PostgreSQL : journalisation des connexions, deconnexions, erreurs, operations de structure et activation de pgAudit. Les journaux doivent ensuite etre collectes, proteges et conserves correctement.

A l'oral : « Je ferme l'acces public a la base, je chiffre les connexions et je prepare la restauration en cas d'incident. Les journaux aident a comprendre ce qui s'est passe. »

## 7. Corriger Docker

L'image etait deja non-root et sans shell. Il manquait un `HEALTHCHECK`.

Le controle appelle `http://127.0.0.1:1337/openapi.json` avec Python, deja present dans l'image. Il n'ajoute ni curl ni shell. Si l'application ne repond pas correctement plusieurs fois, Docker peut la marquer `unhealthy`. Un HEALTHCHECK seul ne garantit pas un redemarrage automatique.

Verifications locales : utilisateur UID 65532, absence de shell et d'outils d'administration, application HTTP 200 et statut Docker `healthy`.

A l'oral : « Un conteneur peut etre lance alors que son application ne fonctionne plus. Le HEALTHCHECK verifie que le serveur repond vraiment. »

## 8. Documenter les exceptions sans cacher le risque

Deux annotations sont presentes dans `infra/main.tf` :

1. `CKV_GCP_62` : les journaux d'acces du bucket ne sont pas configures dans cet exercice sans deploiement. On ne pretend pas qu'une journalisation d'organisation existe.
2. `CKV_GCP_79` : PostgreSQL 15 est conserve pour suivre le sujet. Cette regle demande la derniere version majeure reconnue par Checkov 3.4.14 ; ce n'est pas une regle sur les flags d'audit, contrairement a l'explication du sujet.

Les commentaires indiquent le responsable `thesnake94`, l'echeance `2027-01-11`, la justification et la revue requise avant production. Aucune validation AppSec n'est inventee. Ces exceptions pedagogiques ne constituent pas une approbation de production.

Attention : la date dans un commentaire `checkov:skip` n'est pas controlee automatiquement par Checkov. Une revue ou un controle additionnel doit faire respecter son expiration.

A l'oral : « Une exception explique pourquoi une regle precise est temporairement acceptee dans un contexte donne. Elle ne corrige pas le risque. Elle doit avoir un responsable et etre reexaminee. »

## 9. Verifier le resultat

Apres correction, en local :

- Terraform : **46 controles reussis, 0 echec, 2 exceptions**.
- Docker : **53 controles reussis, 0 echec, 0 exception**.
- Aucune erreur de parsing.
- `terraform fmt` effectue ; `terraform init -backend=false` puis `terraform validate` reussis. Init telecharge le fournisseur, validate verifie la configuration ; aucun ne deploie les ressources.
- `.terraform.lock.hcl` versionne pour fixer le fournisseur resolu ; caches et etats Terraform exclus de Git.

Execution verte verifiee : https://github.com/thesnake94/python-insecure-app/actions/runs/48794629892

Elle confirme les memes compteurs et la publication reussie du SARIF. Captures originales disponibles localement dans `../tp-checkov-preuves/01-checkov-rouge.png` et `../tp-checkov-preuves/02-checkov-vert.png` (dossier voisin du depot, non versionne).

## Quoi montrer a l'ecran, dans l'ordre

1. La PR et l'onglet Commits : montrer le premier commit vulnerable et le correctif.
2. L'execution rouge, job **Checkov IaC Quality Gate**, etape **Run Checkov IaC Scan**. Montrer notamment `CKV_GCP_28`, `CKV_GCP_2`, `CKV_GCP_6`.
3. Le diff de `infra/main.tf` : `allUsers` retire, plage SSH restreinte, `ipv4_enabled = false`, TLS et sauvegardes.
4. Les deux commentaires `checkov:skip` avec leurs justifications et echeances.
5. Le `HEALTHCHECK` de `Dockerfile.hardened`.
6. `.github/workflows/checkov.yml` : declencheurs, frameworks, `soft_fail: false`, rapports.
7. L'execution verte et son resume **0 failed**, puis les rapports dans Security > Code scanning ou les artefacts du run.
8. Les regles de protection de `main` pour montrer que le controle est obligatoire.

Captures attendues : conserver une capture des logs du run rouge listant les regles Terraform, puis une capture du run vert et de ses compteurs. Ne pas supprimer l'ancien run rouge.

## Reponses aux trois questions

### 1. Pourquoi agir avant le deploiement ?

Dans la PR, une correction reste une modification de fichier. En production, la ressource peut deja etre exposee et ses donnees copiees avant la detection. Il faut alors contenir l'incident, analyser les acces et corriger l'environnement. Checkov permet donc de reduire le risque et le cout en intervenant tot : c'est le Shift Left. Le CSPM reste complementaire pour detecter les changements manuels, les derives et les risques visibles seulement dans le Cloud reel.

### 2. Que doit contenir une exception ?

Les trois mecanismes ont le meme but : exclure explicitement une alerte connue. `nosemgrep` concerne le code, `.trivyignore` les vulnerabilites de composants et `checkov:skip` les configurations d'infrastructure.

Pour une exception tracable, on attend trois groupes d'informations : **une justification technique et un perimetre precis**, **un responsable et une approbation tracable par une personne habilitee**, **une date d'expiration ou de reevaluation**. La revue de code ou un ticket conserve la preuve de decision. Cette bonne gouvernance contribue a l'auditabilite ; elle ne garantit pas a elle seule la conformite ISO 27001 ou DORA.

Dans notre TP, les exceptions sont marquees comme pedagogiques et non approuvees pour la production.

### 3. Pourquoi un workflow par scanner ?

Les scanners peuvent travailler en parallele et leurs noms indiquent rapidement la nature du probleme : secret, code, dependance, image ou infrastructure. Cela aide les developpeurs a corriger le bon fichier sans attendre un pipeline monolithique. Les rapports SARIF compatibles centralisent les resultats dans GitHub Code scanning ; les logs, commits, PR, artefacts et exceptions conservent les preuves. Les controles obligatoires empechent de fusionner tant que les exigences ne sont pas respectees.

Ce fork contient actuellement quatre workflows : Gitleaks, Trivy SCA, Trivy image et Checkov. Les six du schema du cours representent l'architecture cible : ne pas pretendre que les deux autres scanners existent dans ce fork. Le SARIF est affiche dans **Code scanning**, pas dans les alertes Dependabot.

## Conclusion orale courte

« J'ai ajoute un controle de securite de l'infrastructure dans GitHub Actions. J'ai d'abord obtenu un echec avec des configurations volontairement dangereuses, puis j'ai corrige les droits, le reseau, la base et le controle de sante Docker. Le scan passe avec deux exceptions pedagogiques identifiees. Aucun Cloud n'a ete deploye et Checkov est obligatoire avant la fusion. »

Documentation de reference : https://www.checkov.io/2.Basics/Suppressing%20and%20Skipping%20Policies.html et https://github.com/bridgecrewio/checkov-action/tree/v12
