# listing_kit — design

Ce document décrit la conception **actuelle** de la gem. Le README est la
référence d'utilisation (noms exacts, exemples) ; l'historique des décisions
est en fin de document.

## Intention

Filtrer, trier et paginer les listes d'une API JSON Rails demande souvent des
concerns de contrôleur et du code répétitif (un scope de filtre par modèle, des
paramètres permis par contrôleur). La gem propose ce système sous une forme
déclarative et réutilisable, sans effet de bord sur les applications hôtes.

## Objectifs

- Gem `listing_kit` (module `ListingKit`), Rails 7.0 → 8.1, Ruby ≥ 3.2,
  testée sur SQLite, PostgreSQL et MySQL.
- DSL de contrôleur : `filterable`, `sortable`, `paginate`, `listing_serializer` ;
  `listing_for(relation)` applique le tout.
- Définitions de filtres et tris personnalisés dans le modèle
  (`listing_filter`, `listing_sort`), surchargeables par contrôleur.
- Pagination par offset (total optionnel) et par curseur keyset.
- Contrat HTTP par défaut simple
  (`filters`, `sorting[][name|direction]`, `page_number`, `page_size`,
  enveloppe `page_number, page_size, page_count, total_count, list` avec
  `total`), entièrement renommable.

## Non-objectifs

- Rendre les erreurs HTTP (l'application garde son format via `rescue_from`).
- Opérateurs de filtre génériques (`gt`, `like`…), recherche plein texte,
  sérialisation des enregistrements.
- Relations groupées (`group`), jointures `has_many` dans les définitions.

## Anti-objectifs

- Effets de bord dans l'application : rien de public ni de privé ajouté aux
  contrôleurs ou aux instances de modèles, pas de modification globale
  d'ActionController / ActiveRecord, pas de dépendance hors Rails.
- Laisser un client filtrer ou trier sur un champ non déclaré, ou faire
  atteindre la base à une valeur de requête non échappée.

## Architecture

- **Concerns fins** (ce que voit l'application) : `Filtering`, `Sorting`,
  `PaginationSettings` (DSL `paginate`), `OffsetPagination`,
  `CursorPagination`, `Pagination` (inclut les deux modes), `Controller`
  (inclut tout, ajoute `listing_for`). Ils n'ajoutent que le DSL de classe,
  des attributs de classe préfixés `listing_*` sans lecteur d'instance, et
  quelques méthodes `protected` documentées. Un test le vérifie.
- **`ListingKit::Model`** (`extend`) : `listing_filter`, `listing_sort` et deux
  attributs de classe ; aucune méthode d'instance.
- **Objets internes** : `Filterer`, `Sorter` (résolution en `SortTerm`),
  `Definitions` / `FilterDeclaration` / `SortDeclaration` (validation et fusion
  des définitions), `FilterValue` (conversion stricte des valeurs `sql:`),
  `PaginationOptions` (réglages effectifs d'une requête), `OffsetPaginator`,
  `CursorPaginator` (keyset), `Cursor` (jeton), `SortSql` (nœuds SQL), `Page`,
  `Result`, `DefaultSerializer`, `Configuration`.
- Réglages par contrôleur en `class_attribute` (nil = suivre la configuration
  globale, lue à chaque requête) ; héritage sans fuite entre contrôleurs frères.

## Filtres

Pour chaque clé de `params[filters]` : non déclarée → `FilterNotAllowedError`
(ou ignorée, `undeclared: :ignore`, réglable par contrôleur et globalement) ;
définition du contrôleur fusionnée sur celle du modèle → lambda, nom de scope
ou expression `sql:` ; sinon colonne (`where`) ; sinon `FilterNotExistsError`.

Valeurs : scalaire ou tableau de scalaires, vérifiés à la main (jamais via
`permit`, pour ne pas déclencher `action_on_unpermitted_parameters`) ; hash ou
fichier → `FilterNotAllowedError`. Filtres `sql:` : comparaison `=` / `IN`
(`nil` dans un tableau → `OR IS NULL`), valeur convertie strictement avec
`type:` (nombres bornés, non finis refusés, booléens stricts) sinon
`InvalidFilterValueError`, texte sans `type:`.

## Tris

Résolution d'un nom déclaré : définition du contrôleur fusionnée sur celle du
modèle → lambda / nom de scope (`kind :lambda`), expression `sql:`
(`:expression`), sinon colonne (`:column`, avec `nulls:` éventuel), sinon
`SortNotExistsError`. Fusion : `sql:` dans le contrôleur remplace ; des
ajustements seuls (`nulls:`, `type:`, `joins:`) s'appliquent sur la définition
`sql:` du modèle ; un ajustement qui serait ignoré lève `ArgumentError`.

Ordre effectif : critères demandés (nom répété → première direction), sinon
défaut du contrôleur, sinon `config.sorting.default`, sinon clé primaire
croissante (`false` désactive, en mode offset). Les colonnes de clé primaire
non déjà triées sont ajoutées en départage (direction du dernier critère). Le tri remplace tout `order` existant de la relation.
`nulls:` ajoute un critère `CASE WHEN expr IS NULL` portable avant l'expression.

## Pagination par offset

`page_number` / `page_size` bornés (voir README). Sans total : `LIMIT n+1`
pour `has_next_page`. Avec total : `COUNT` sans `order`, `page_count`.

## Pagination par curseur

- Termes : colonnes et expressions ; une lambda / nom de scope →
  `SortNotCursorableError`. Clé primaire en départage, obligatoire et présente
  dans le `select`.
- Jeton : JSON en Base64 URL-safe `{d, v, o, k}` — direction, valeurs, empreinte
  du tri (noms, directions, placement des NULL), types des valeurs d'expressions
  non typées — signé HMAC (SHA-256 par défaut, SHA-384 / SHA-512 au choix,
  signature tronquée à la moitié du HMAC) avec `config.pagination.cursor.secret`
  (défaut : `secret_key_base` Rails ; sans secret, non signé), ou chiffré
  AES-256-GCM avec une clé dérivée du même secret si `cursor.encrypt` (illisible
  et infalsifiable ; secret obligatoire). Jeton illisible,
  mal signé, d'un autre tri ou aux valeurs invalides (types, non finis) →
  `InvalidCursorError`.
- Valeurs du dernier / premier enregistrement : lues sur l'enregistrement pour
  les colonnes sélectionnées, sinon par une requête sur la clé primaire (aucune
  colonne interne ajoutée aux enregistrements, sauf avec `DISTINCT` et un tri
  `sql:` / `nulls:`, où les expressions de tri sont ajoutées au `SELECT` sur
  toutes les bases parce que PostgreSQL l'exige).
- `WHERE` : forme développée `(t1 après v1) OR (t1 = v1 AND t2 après v2)…`,
  avec gestion des NULL (placement déclaré, sinon celui de la base :
  PostgreSQL NULL = plus grand, MySQL / SQLite = plus petit) ; ou comparaison
  de tuples `(t1, t2) > (v1, v2)` sur PostgreSQL et SQLite quand tous les
  termes sont des colonnes `NOT NULL` dans le même sens (MySQL n'en fait pas
  un parcours d'index) ; réglable par `cursor.row_comparison` (`:auto`, `true`,
  `false`). Page précédente : comparaisons et ordre inversés.
- `LIMIT n+1` ; `prev_cursor` et total optionnels. Lignes supprimées : une page
  précédente incomplète renvoie la première page, une page suivante vide
  renvoie la dernière page.

## Réponse

`listing_for` renvoie un `Result` : collection des enregistrements de la page
(`Enumerable`, `to_ary`) avec les métadonnées (`Page`). `as_json` rend
l'enveloppe via le serializer d'enveloppe (`config.serializer` ou
`listing_serializer`, objet `call(result)`) ; `wrap(serialized)` y place la
sortie d'un serializer d'enregistrements. `DefaultSerializer` n'émet que les
clés pertinentes pour le mode et les options (`total_enabled`, `prev_enabled`).

## Configuration

Sections `filtering` (param, undeclared), `sorting` (param, undeclared,
default), `pagination` (mode, page_size, max_page_size, page_size_param ;
`offset` : total, page_number_param ; `cursor` : total, prev, param, secret,
encrypt, digest, row_comparison),
plus `serializer`. `configure` valide la cohérence à la fin du bloc.

## Contraintes

- Dépendances d'exécution : `activesupport`, `actionpack`, `activerecord`
  (`>= 7.0, < 9`) ; rien d'autre, y compris côté bibliothèque standard
  (`base64` remplacé par `pack`).
- Tests : Minitest, SQLite / PostgreSQL / MySQL (Docker en local, services en
  CI), Rails 7.0 → 8.1, intégrations Pundit / Alba / Blueprinter ; couverture
  SimpleCov exigée à 100 % (lignes et branches) sur chaque base.

## Historique des décisions (Johann)

1. DSL déclaratif plutôt qu'une surcouche ransack / kaminari.
2. Ruby ≥ 3.2 ; Rails 7 et 8.
3. Paramètres non déclarés : erreur par défaut, ignorables par réglage ;
   réglage séparé pour filtres et tris (`undeclared:`), l'ancien
   `undeclared_params` supprimé.
4. Configuration globale complète, puis découpée en sections.
5. Pagination par curseur ajoutée, tris par scope interdits dans ce mode.
6. Total optionnel dans les deux modes, désactivé par défaut (aussi en offset).
7. `per_page` renommé `page_size` / `max_page_size`.
8. Tri par défaut sur la clé primaire et départage par la clé primaire.
9. Tris par expression, jointure et placement des NULL (`sql:`, `joins:`,
   `type:`, `nulls:`) gérés par la gem ; tests sur trois bases.
10. Concerns de pagination séparés ; empreinte minimale dans l'application.
11. Définitions dans le modèle (`ListingKit::Model`) avec surcharge possible
    par contrôleur ; conventions `filter_by_*` / `sort_by_*` supprimées ;
    noms de scope acceptés comme définitions.
12. Licence MIT ; nom `listing_kit` conservé ; méthode `listing_for`.
13. `Result` utilisable comme collection, enveloppe ajoutée par `wrap`
    (variante retenue pour s'intégrer aux applications qui sérialisent et
    construisent leur enveloppe elles-mêmes).
14. Chiffrement optionnel des jetons curseur (`encrypt`), en plus de la
    signature par défaut, pour les tris sur des champs non affichés ; digest
    HMAC configurable (SHA-256 / 384 / 512).
15. Couverture de tests mesurée (SimpleCov) et exigée à 100 % sur chaque base ;
    comparaison de tuples rendue configurable pour tester chaque chemin partout.
