# TP DevSecOps — SCA avec Trivy

## Dépôt et scénario

- Fork : https://github.com/thesnake94/python-insecure-app
- Source : https://github.com/trottomv/python-insecure-app
- PR : https://github.com/thesnake94/python-insecure-app/pull/1
- Branche : `test/sca-vulnerabilities`
- État observé le 10 décembre 2026 avec Trivy 0.77.0.

## Déroulement à présenter à l'oral

### 1. Examiner le fork

Le fork existait déjà. Son clone propre a été réutilisé sans réécrire son historique.
`requirements/common.in` déclare les bibliothèques applicatives ; `base.in` déclare
les outils. Dans ce projet, `pyproject.toml` configure Ruff et ne déclare pas les
dépendances applicatives. Les fichiers `.in` ne constituent pas un inventaire
résolu complet que Trivy détecterait automatiquement.

### 2. Ajouter un workflow autonome

`.github/workflows/trivy.yml` s'exécute sur push vers main, PR vers main et à la
demande. Le checkout récupère les fichiers ; Trivy scanne le filesystem sans
construire ni démarrer l'application. `scanners: vuln` limite ce job au SCA.

La politique est `HIGH,CRITICAL` avec `ignore-unfixed: true` et `exit-code: '1'`.
Le premier scan produit du JSON ; une étape `always()` l'affiche en tableau et le
convertit en SARIF. Le même résultat sert donc aux logs, au rapport téléchargé et
à GitHub Code scanning. Les droits `contents: read`, `actions: read` et
`security-events: write` permettent ces opérations. Les actions sont fixées à des
SHA et la version de Trivy est explicite.

SARIF alimente **Code scanning**, pas les alertes Dependabot : ce sont des services
distincts. Un job rouge ne bloque la fusion que si le contrôle est rendu obligatoire
dans les règles de protection de branche.

### 3. Provoquer le rouge

Un premier commit dans la PR ajoute exactement le manifeste de l'énoncé :

```text
fastapi==0.115.0
jinja2==3.0.0
urllib3==1.26.5
```

Le run initial est rouge, code 1, avec **7 vulnérabilités HIGH** dans urllib3 :

| Identifiant | Versions corrigées indiquées par le rapport |
|---|---|
| CVE-2023-43804 | 2.0.6 ou 1.26.17 |
| CVE-2025-66418 | 2.6.0 |
| CVE-2025-66471 | 2.6.0 |
| CVE-2026-21441 | 2.6.3 |
| CVE-2026-44431 | 2.7.0 |
| CVE-2026-97687 | 2.8.0 |
| CVE-2026-97689 | 2.8.0 |

Run : https://github.com/thesnake94/python-insecure-app/actions/runs/48572414846

L'upload SARIF réussit malgré le rouge du scan. Plusieurs CVEs peuvent affecter
un même paquet. Jinja2 ancien ne produit pas nécessairement une alerte répondant
au filtre HIGH/CRITICAL : il faut commenter les résultats réels, pas inventer ceux
attendus par l'énoncé.

### 4. Corriger les versions et résoudre les transitives

Jinja2 passe à 3.1.6, urllib3 à 2.8.0 et FastAPI à 0.166.0. Les déclarations sont
alignées dans `requirements/common.in`. `uv pip compile` génère `requirements.txt`
avec les versions exactes des dépendances directes et transitives : 61 paquets.

Ce choix évite de remplacer les versions exactes par de simples `>=` : par défaut,
le parseur pip de Trivy traite les versions exactes, et un résultat vide sur des
contraintes non reconnues pourrait donner un faux sentiment de sécurité.

Le scan complet a aussi découvert **GHSA-hq85-5cpj-mr62**, CRITICAL, dans uv 0.12.24.
Ce problème concerne son magasin de certificats. uv est mis à jour vers 0.13.14
dans `requirements/base.in` puis le manifeste est régénéré. Ne pas ignorer cette
alerte sous prétexte qu'uv est un outil : il participe à la chaîne de construction.

### 5. Documenter l'exception sans fausse justification

`.trivyignore` contient l'exemple `CVE-2021-33503 exp:2026-12-31`, accompagné de sa
justification et du statut de revue. Cette CVE est déjà corrigée en urllib3 1.26.5 :
elle n'est donc pas applicable au premier manifeste, ni au manifeste corrigé.
Cette entrée sert à illustrer la gouvernance, elle n'explique pas le passage au vert.

La syntaxe `exp:2026-12-31` est interprétée par Trivy ; une date uniquement écrite
en commentaire n'aurait pas imposé d'expiration automatique. Aucune validation par
un Security Champion n'est inventée : la revue reste à obtenir pour une vraie
exception de production. Une exposition interne n'est pas une preuve suffisante
d'inatteignabilité.

### 6. Vérifier

- Le scan local HIGH/CRITICAL avec correctif disponible passe même avec
  `--ignorefile /dev/null` : aucune alerte bloquante n'est cachée par l'exception.
- `pip check` ne signale aucun conflit dans le conteneur de validation.
- Le test existant passe : `1 passed`.
- Le correctif est poussé sur la même branche pour déclencher un nouveau run.
- Le code applicatif volontairement vulnérable n'est pas rendu sûr par ce TP SCA.
  Par exemple, la construction d'un template à partir d'une entrée reste une
  question de code et doit être traitée par SAST et une correction applicative.

Le fork conserve son workflow Gitleaks et reçoit un workflow Trivy séparé.
Les workflows Semgrep et TruffleHog des précédents TPs restent dans leurs dépôts
respectifs ; ils ne sont pas ajoutés dans le cadre de ce changement SCA.

## Réponses aux trois questions

### 1. Dépendances directes et transitives

Une dépendance directe est choisie et déclarée par l'équipe. Une transitive est
introduite par une autre dépendance : ici requests utilise urllib3. Dans le premier
manifeste de démonstration, urllib3 est également déclaré directement, volontairement.
Sans inventaire résolu, les transitives peuvent rester invisibles aux développeurs.
Une bibliothèque commune déployée indirectement dans de nombreux produits, comme
Log4j, augmente ainsi la surface et l'impact potentiels. Il n'existe cependant pas
de règle disant qu'une dépendance transitive serait intrinsèquement plus vulnérable.

### 2. Politique ignore-unfixed

Dans ce TP, le contrôle bloquant se concentre sur les alertes élevées ou critiques
pour lesquelles une mise à jour est disponible. Cela rend la remédiation directement
actionnable et évite certains blocages sans version corrigée. Ce n'est pas une règle
universelle : une vulnérabilité sans correctif peut imposer de retirer un composant,
de changer de bibliothèque ou de mettre en place une mesure compensatoire.

Le tableau de bord des risques doit conserver toutes les vulnérabilités, y compris
sans correctif et celles faisant l'objet d'exceptions. Il sert au suivi du risque,
alors que la Quality Gate applique une politique de livraison. Un inventaire complet
ne doit utiliser ni le filtre de sévérité ni l'exclusion des vulnérabilités non corrigées.

### 3. Analyse d'atteignabilité et priorité opérationnelle

L'analyse d'atteignabilité cherche à établir si l'application et ses entrées peuvent
atteindre le code vulnérable dans la configuration réellement déployée. Une absence
d'appel apparent ne suffit pas : imports dynamiques, plugins, réflexion et changements
de configuration doivent être considérés. Trivy FS ne prouve pas cette propriété.

Une preuve documentée d'inatteignabilité peut justifier une baisse de priorité
opérationnelle, par exemple P0 vers P3, après revue. Elle ne modifie pas le score CVSS
de la CVE ni ne garantit un risque nul pour toutes les futures versions. La décision
doit être bornée au contexte, attribuée à un responsable et réexaminée à expiration.

## Sources et commandes utiles

- Couverture Python : https://trivy.dev/docs/latest/coverage/language/python/
- Exclusions et expiration : https://trivy.dev/docs/latest/configuration/filtering/
- CVE-2021-33503 : https://github.com/advisories/GHSA-q2q7-5pp4-w6pg
- Alerte uv : https://github.com/advisories/GHSA-hq85-5cpj-mr62

```bash
# Régénérer l'inventaire exact après modification des .in
uv pip compile requirements/common.in --output-file requirements.txt --upgrade

# Quality Gate
trivy fs --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 .

# Inventaire des risques sans le filtre de la Quality Gate ni les exclusions
trivy fs --scanners vuln --ignorefile /dev/null --format json --output risks.json .
```
