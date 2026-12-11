# TP — Durcissement Docker et scan d'image Trivy

## Projet et preuves

- Fork : https://github.com/thesnake94/python-insecure-app
- PR : https://github.com/thesnake94/python-insecure-app/pull/2
- Branche : `feature/container-hardening`, issue des dependances corrigees du TP SCA.
- Run initial rouge : https://github.com/thesnake94/python-insecure-app/actions/runs/48757277633
- Commit initial : `3b9f2bc`, contenant `Dockerfile.vulnerable`.
- Commit de durcissement : `dad92f7` ; le Dockerfile vulnerable y est supprime.

## Tableau mesure avant/apres

Mesures locales du 11 decembre 2026, images Linux amd64, meme Trivy 0.77.0 et meme
base de vulnerabilites. Le scan comparatif est HIGH/CRITICAL **sans** ignore-unfixed
et sans fichier d'exclusion. Les tailles sont les octets de Docker inspect / 1 000 000,
donc des Mo decimaux non compresses ; pas la taille du telechargement.

| Mesure | vulnerable | hardened |
|---|---:|---:|
| Taille (Mo) | 1365,41 | 140,75 |
| Reduction de taille | — | 89,69 % |
| Utilisateur configure | vide : root par defaut | nonroot:nonroot |
| UID mesure dans le processus | 0 | 65532 |
| /bin/sh, bash | presents | absents |
| curl, wget, gcc, nc | presents | absents |
| apt | present | absent |
| pip et uv dans le runtime | presents | absents |
| Paquets OS inventories | 476 | 38 |
| Occurrences HIGH OS | 482 | 38 |
| Occurrences CRITICAL OS | 6 | 0 |
| Occurrences HIGH Python | 5 | 0 |
| Total occurrences HIGH/CRITICAL | 493 | 38 |
| Identifiants de vulnerabilite distincts | 271 | 19 |
| Occurrences HIGH/CRITICAL avec correctif indique | 170 | 0 |

Une meme CVE affectant plusieurs paquets donne plusieurs occurrences. Ces nombres
ne doivent donc pas etre presentes comme autant de CVEs uniques. En CI, le premier
rapport filtre les alertes sans correctif : 163 HIGH + 2 CRITICAL OS et 5 HIGH Python,
soit **170 alertes bloquantes**. Les 38 alertes restantes apres durcissement restent
des risques a surveiller, meme si `ignore-unfixed` les retire du Quality Gate.

## Explication simple de chaque etape

### 1. Partir d'une base connue

Les dependances corrigees du TP SCA sont reutilisees sans fusion automatique de la
PR precedente et sans reecriture d'historique. Une nouvelle branche isole ce TP.
Le fichier `.dockerignore` excluait tous les `.txt` : ajout de `!requirements.txt`
pour que Docker puisse recevoir le manifeste dans son contexte de construction.

A l'oral : « Avant de securiser l'image, je m'assure que le build utilise bien les
dependances que j'ai choisies. »

### 2. Construire la mauvaise version pour comparer

`Dockerfile.vulnerable` part de `python:3.13`, installe curl, wget, netcat et vim,
conserve les autres outils de l'image complete et ne declare aucun USER. Le
processus part donc en root. L'image n'est pas deployee ni exposee a Internet.

```powershell
docker images python-insecure-app
docker run --rm --entrypoint whoami python-insecure-app:vulnerable
docker run --rm --entrypoint /bin/sh python-insecure-app:vulnerable -c "which bash curl wget gcc nc"
```

A l'oral : « Root donne trop de droits, les outils facilitent les actions d'un
attaquant, et l'image complete contient beaucoup de composants inutiles. »

### 3. Ajouter le controle d'image en CI

`.github/workflows/trivy-image.yml` est distinct de `trivy.yml`. Le premier construit
et scanne l'image ; le second analyse les dependances dans le depot. Les anciens
workflows Semgrep/TruffleHog restent dans les depots de leurs TPs respectifs.

Le build et le scan sont dans le meme job : l'image locale du runner est accessible
au scanner sans publication dans un registre. Le tag utilise le SHA du commit pour
identifier la version auditee. JSON, tableau lisible et SARIF sont derives du meme
rapport. `always()` conserve et publie le rapport meme lorsque le scanner echoue.
La categorie SARIF distingue le scan de conteneur du scan de dependances.

La politique est HIGH/CRITICAL avec version corrigee disponible, code de sortie 1.
Le run initial echoue bien a l'etape Trivy et reussit l'upload SARIF : ce n'est pas
une erreur de build ou de droits d'upload.

### 4. Construire une version multi-stage

Le **builder** utilise Python 3.13 sur Debian 13 pour installer les dependances
dans `/opt/venv`. Il possede les outils d'installation, mais ce stage n'est pas
l'image de production. `pip` et `uv` sont retires du venv apres installation.

Le **runtime** part de Google Distroless Debian 13 nonroot. Seuls le venv et `app/`
sont copies depuis le build. Le compte nonroot a l'UID 65532. L'image n'a pas de
shell, apt, curl, wget, gcc ou nc. Les images du build durci sont figees par digest.

Un lien vers `/usr/bin/python` est prepare dans le builder, selon l'exemple officiel
Google : le venv doit referencer un interpreteur qui existe dans le runtime. Copier
un venv pointant vers `/usr/local/bin/python` sans adapter les chemins peut casser
le demarrage. Uvicorn est lance directement par Python avec une forme exec JSON,
sans shell et sans passer par un outil d'installation.

A l'oral : « Je garde les outils dans l'atelier de fabrication ; je livre seulement
ce dont l'application a besoin pour fonctionner. »

### 5. Prouver le fonctionnement et le durcissement

```powershell
docker build -f Dockerfile.hardened -t python-insecure-app:hardened .
docker inspect --format='{{.Config.User}}' python-insecure-app:hardened
docker run --rm --entrypoint /bin/sh python-insecure-app:hardened
py scripts/verify_container.py python-insecure-app:hardened
```

La tentative `/bin/sh` echoue volontairement avec `no such file or directory`.
Le smoke test mesure l'UID reel, verifie les chemins et l'absence des modules
pip/uv, importe FastAPI puis attend un HTTP 200 sur `/openapi.json`. Il demarre
le conteneur sans port publie, avec reseau externe coupe, filesystem en lecture
seule, capabilities retirees et no-new-privileges. Le conteneur de test est ensuite
arrete et supprime. Le premier essai HTTP immediat a rencontre un demarrage encore
en cours ; le test final attend explicitement la disponibilite du serveur.

### 6. Basculer le pipeline

Le workflow construit maintenant `Dockerfile.hardened` et execute le smoke test
avant Trivy. `Dockerfile.vulnerable` est supprime du dernier etat de la branche,
mais son ancien commit reste consultable pour la demonstration avant/apres.
La PR n'est pas fusionnee automatiquement afin de conserver les preuves du TP.

## Scanner localement avec Docker sous PowerShell

```powershell
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v "${PWD}:/repo" -v tp-trivy-cache:/root/.cache/ -w /repo aquasec/trivy:0.77.0 image --scanners vuln --severity HIGH,CRITICAL --ignorefile /dev/null --format json --output .trivy/container-hardened.json python-insecure-app:hardened
```

Pour le Quality Gate, ajouter `--ignore-unfixed --exit-code 1`. Le socket Docker
donne au scanner acces aux images locales ; il n'est pas monte dans l'application.
Les rapports locaux restent dans `.trivy/` (ignore de Git).

## Reponses aux trois questions

### 1. Root et container breakout

Une RCE execute du code avec les droits du processus compromis. En root dans le
conteneur, l'attaquant a davantage de possibilites de modifier son environnement,
ses fichiers et les volumes accessibles. Les namespaces ne constituent pas une
barriere absolue : le noyau est partage et une faille d'isolation, des capabilities
excessives ou un montage dangereux peuvent aggraver l'impact. Root dans un
conteneur n'est cependant pas automatiquement root sur l'hote. Nonroot reduit les
privileges mais ne remplace ni les correctifs, ni les autres protections runtime.

### 2. Distroless et diagnostic

Sans shell, telechargeur ou compilateur, les commandes classiques de
post-exploitation deviennent plus difficiles a employer. Cela retire des outils
immediatement disponibles et reduit les composants a maintenir. Cela n'empeche
pas tout code malveillant : Python reste present et peut ouvrir des sockets ou
executer du code. L'application conserve aussi ses vulnerabilites de code tant
qu'elles n'ont pas ete corrigees par ailleurs.

Pour diagnostiquer, les Ops utilisent les logs structures, traces et metriques,
ou un conteneur ephemere de debug comme `kubectl debug` avec les droits et le
perimetre adaptes. Ils ne rajoutent pas durablement un shell dans l'image de
production. Une image debug distincte peut aussi etre utilisee en environnement
controle.

### 3. Trivy FS contre Trivy Image

Le scan FS de notre depot connait les dependances declarees mais ne contient pas
le systeme Debian de l'image. Le scan Image ajoute les paquets OS et bibliotheques
systeme, les paquets Python effectivement installes, ainsi que certains binaires
embarques. Il revele donc les composants herites de l'image de base, les outils
ajoutes par apt et les ecarts entre manifeste et contenu reel.

Ce n'est pas une limite universelle de la commande FS : scanner un filesystem
extrait ou un SBOM complet peut aussi exposer certains de ces composants. La
distinction porte ici sur les cibles scannees, depot source contre image construite.
Le scan d'image n'audite pas automatiquement le noyau de l'hote ; des alertes sur
`linux-libc-dev` concernent le paquet d'en-tetes present dans l'image, pas la preuve
qu'un noyau vulnerable y serait execute.

## Parcours d'ecran pour l'oral

1. Ancien commit de la PR : image complete, outils et absence de USER.
2. Run rouge : tableau Trivy et correctifs disponibles.
3. `Dockerfile.hardened` : builder, runtime, COPY et USER.
4. Terminal : tailles, UID et rejet de `/bin/sh`.
5. Run vert : smoke test, scan et upload SARIF reussis.

Sources officielles :
- https://github.com/GoogleContainerTools/distroless/blob/main/python3/README.md
- https://github.com/GoogleContainerTools/distroless/blob/main/examples/python3-requirements/Dockerfile
- https://github.com/aquasecurity/trivy-action
