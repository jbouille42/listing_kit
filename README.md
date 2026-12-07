# listing_kit

Filtrer, trier et paginer les endpoints `index` d'une API Rails avec un DSL
déclaratif dans les contrôleurs. Pagination par offset ou par curseur (keyset).

- Ruby ≥ 3.2, Rails 7.0 → 8.1 ; testé sur SQLite, PostgreSQL et MySQL
- Aucune dépendance en dehors de Rails (`activesupport`, `actionpack`, `activerecord`)

## Installation

```ruby
# Gemfile
gem "listing_kit", github: "jbouille42/listing_kit"
```

## Démarrage rapide

```ruby
class ApplicationController < ActionController::API
  include ListingKit::Controller
  rescue_from ListingKit::Error, with: :render_bad_request

  private

  def render_bad_request(error)
    render json: { message: error.message }, status: :bad_request
  end
end

class CategoriesController < ApplicationController
  filterable :id, :parent_id, :status
  sortable :id, :label, :created_at, default: { id: :asc }
  paginate page_size: 50, max_page_size: 200, total: true

  def index
    render json: listing_for(Category.where(company: current_company))
  end
end
```

```
GET /categories?filters[parent_id]=1&sorting[][name]=label&page_number=2
```

```json
{ "page_number": 2, "page_size": 50, "page_count": 3, "total_count": 120, "list": [ … ] }
```

## Contrôleur

`ListingKit::Controller` inclut `ListingKit::Filtering`, `ListingKit::Sorting`
et `ListingKit::Pagination`, et ajoute `listing_for(relation)`. Les trois
modules peuvent aussi être inclus séparément (`listing_for` n'existe alors pas).

| DSL | Rôle |
|---|---|
| `filterable :a, :b, undeclared:` | filtres acceptés |
| `sortable :a, :b, default:, undeclared:` | tris acceptés, tri par défaut |
| `paginate page_size:, max_page_size:, mode:, total:, prev:` | pagination |
| `listing_serializer obj` | forme de l'enveloppe de réponse |

Les réglages d'un contrôleur sont hérités par ses sous-classes et n'affectent
jamais ses frères. `filterable` et `sortable` ajoutent à la liste héritée ;
`paginate` ne remplace que les options passées. Les noms doivent être des
`Symbol` ou des `String`.

`listing_for(relation)` applique filtres, tri et pagination et renvoie un
`ListingKit::Result` (voir [Réponse](#réponse)).

## Modèle : définir les filtres et tris personnalisés

Une colonne simple se filtre et se trie sans rien déclarer. Pour le reste, les
définitions vivent dans le modèle ; le contrôleur choisit seulement ce qu'il
expose.

```ruby
class Product < ApplicationRecord
  extend ListingKit::Model

  # Filtres : lambda, nom de scope, ou expression SQL comparée à la valeur
  listing_filter :search,   ->(value) { where("products.title ILIKE ?", "%#{value}%") }
  listing_filter :since,    :published_since             # appelle published_since(valeur)
  listing_filter :category, sql: "categories.label", joins: :category
  listing_filter :price,    sql: "products.price", type: :decimal

  # Tris : lambda, nom de scope, expression SQL, ou placement des NULL d'une colonne
  listing_sort :popularity,   ->(direction) { order(views_count: direction) }
  listing_sort :recent,       :by_publication             # appelle by_publication("asc" | "desc")
  listing_sort :title,        sql: "LOWER(products.title)"
  listing_sort :category,     sql: "categories.label", joins: :category
  listing_sort :release,      sql: "COALESCE(products.released_on, products.created_on)", type: :date
  listing_sort :published_at, nulls: :last
end

class ProductsController < ApplicationController
  filterable :search, :since, :category, :price
  sortable :popularity, :title, :category, :release, :published_at, :price
end
```

- **Lambda** : évaluée sur la relation avec la valeur du filtre (ou `"asc"` /
  `"desc"` pour un tri) ; elle doit prendre un argument, et peut appeler
  n'importe quel scope du modèle.
- **Nom de scope** (`Symbol`) : le scope ou la méthode de classe publique est
  appelé avec la valeur ou la direction. Un nom inconnu ou privé lève une
  `ArgumentError` à la première utilisation.
- **`sql:`** : expression SQL écrite par le développeur (jamais par le client).
  Pour un filtre, elle est comparée à la valeur (`=`, `IN` pour un tableau ;
  `nil` dans un tableau correspond aussi aux lignes `NULL`).
- **`joins:`** (avec `sql:`) : passé à `relation.joins` (association ou SQL).
  Une association fait un `INNER JOIN`, qui écarte les lignes sans association
  (et peut donc changer le total) ; un `LEFT JOIN` en SQL les garde.
- **`type:`** (avec `sql:`) : `:integer`, `:decimal`, `:date`, `:datetime`,
  `:boolean`, `:uuid`… ou un objet type ActiveRecord, cherché dans le registre
  de l'adaptateur.
  - Filtre : la valeur est convertie strictement ; une valeur invalide
    (`abc` pour un nombre, `1e400` pour un `:integer` / `:float`, `garbage`
    pour un booléen) lève `InvalidFilterValueError`. Sans `type:`, la valeur est comparée en texte.
  - Tri : sert à relire les jetons curseur. Sans `type:`, la valeur est gardée
    telle que la base la renvoie (dates, heures et décimaux reconnus).
- **`nulls: :first | :last`** (tri) : NULL en tête ou en fin quelle que soit
  la direction (`CASE WHEN … IS NULL`, portable). Seul, il s'applique à une
  colonne.

Une définition prend une lambda, un nom de scope ou `sql:`, jamais deux ; une
lambda ou un nom de scope n'accepte pas d'autre option. `extend
ListingKit::Model` n'ajoute au modèle que `listing_filter`, `listing_sort` et
les attributs de classe `listing_filter_definitions` /
`listing_sort_definitions`, hérités par les sous-classes (qui peuvent
redéfinir un nom). Pour l'avoir sur tous les modèles, l'ajouter dans
`ApplicationRecord`.

### Surcharger une définition dans un contrôleur

`filterable` et `sortable` acceptent `sql:`, `joins:`, `type:` (et `nulls:`
pour un tri), pour un seul nom. Les lambdas et noms de scope ne se déclarent
que dans le modèle.

- Avec `sql:`, la définition du contrôleur remplace celle du modèle (ou en
  crée une).
- Avec seulement des ajustements (`nulls:`, `type:`, `joins:`), ils
  s'appliquent par-dessus la définition `sql:` du modèle. `type:` ou `joins:`
  sans aucun `sql:`, ou un ajustement sur une lambda, lèvent une
  `ArgumentError` à la première requête.

```ruby
class Admin::ProductsController < ApplicationController
  sortable :title, nulls: :first                                  # garde le sql: du modèle
  sortable :supplier, sql: "suppliers.name", joins: :supplier     # définition propre au contrôleur
  filterable :supplier, sql: "suppliers.name", joins: :supplier
end
```

## Requêtes

Les noms de paramètres ci-dessous sont les défauts ; ils se changent dans la
[configuration](#configuration-globale).

### Filtres

```
GET /products?filters[category]=books
GET /products?filters[id][]=1&filters[id][]=2
```

Pour chaque clé :

1. non déclarée par `filterable` → `FilterNotAllowedError` (ou ignorée avec
   `undeclared: :ignore`) ;
2. définition du contrôleur, sinon du modèle → cette définition ;
3. colonne du modèle → `where(colonne => valeur)` ;
4. sinon → `FilterNotExistsError`.

La valeur est un scalaire (chaîne, nombre, booléen, `null` dans un corps JSON)
ou un tableau de scalaires ; un hash imbriqué ou un fichier lève
`FilterNotAllowedError`. Les filtres sur colonne suivent la conversion de
Rails (`abc` sur une colonne entière ne correspond à rien, sans erreur) ; seuls
les filtres `sql:` avec `type:` lèvent `InvalidFilterValueError`.

### Tris

```
GET /products?sorting[][name]=category&sorting[][direction]=desc&sorting[][name]=price
GET /products?sorting[0][name]=category&sorting[1][name]=price
```

`direction` vaut `desc` (insensible à la casse) ou, pour toute autre valeur,
`asc`. La forme indexée (`sorting[0]`, `sorting[1]`…) suit l'ordre numérique
des index. Pour chaque nom :

1. non déclaré par `sortable` → `SortNotAllowedError` (ou ignoré avec
   `undeclared: :ignore`) ;
2. définition du contrôleur, sinon du modèle → cette définition ;
3. colonne du modèle → tri sur la colonne qualifiée par la table ;
4. sinon → `SortNotExistsError`.

Un nom répété garde sa première direction. Le tri de la gem **remplace** un
`order` déjà présent sur la relation (celui d'un scope d'autorisation, par
exemple).

**Sans tri demandé** : le `default:` du contrôleur, sinon
`config.sorting.default`, sinon la clé primaire croissante. Les clés de
`default:` doivent être déclarées dans `sortable` ; `default: nil` revient au
réglage global ; `default: false` (ou `config.sorting.default = false`)
désactive tout tri par défaut **en mode offset** — l'`order` de la relation
est alors gardé. En mode curseur, un tri est toujours appliqué (au minimum la
clé primaire).

**Départage** : la clé primaire est ajoutée en dernier critère quand elle
n'est pas déjà triée, dans la direction du dernier critère, pour que les ex
æquo gardent le même ordre d'une page à l'autre (`ORDER BY position DESC, id DESC`).

### Pagination par offset (défaut)

```
GET /products?page_number=2&page_size=20
```

Par défaut, pas de `COUNT` : `has_next_page` indique s'il reste une page.

```json
{ "page_number": 2, "page_size": 20, "has_next_page": true, "list": [ … ] }
```

Avec `paginate total: true` (ou `config.pagination.offset.total = true`) :

```json
{ "page_number": 2, "page_size": 20, "page_count": 3, "total_count": 42, "list": [ … ] }
```

### Pagination par curseur

```ruby
paginate mode: :cursor                        # ou config.pagination.mode = :cursor
paginate mode: :cursor, prev: true, total: true
```

```
GET /products?page_size=20
GET /products?page_size=20&cursor=eyJkIjoibmV4dCIs…
```

```json
{ "page_size": 20, "next_cursor": "eyJ…", "list": [ … ] }
```

- `prev_cursor` et `total_count` s'ajoutent quand `prev` / `total` sont
  activés. `next_cursor` vaut `null` sur la dernière page, `prev_cursor` sur
  la première. `page_number` est ignoré.
- Les jetons sont **signés** (HMAC) avec `config.pagination.cursor.secret`,
  par défaut le `secret_key_base` de l'application Rails ; un jeton modifié ou
  fabriqué lève `InvalidCursorError`. Sans aucun secret, ils ne sont pas
  signés. Un jeton n'est valable qu'avec le tri qui l'a produit (sinon
  `InvalidCursorError`) ; il n'est pas lié aux filtres ni à `page_size`.
- Signé, un jeton reste **lisible** : il contient les valeurs de tri du
  dernier élément (trier par un champ non affiché, comme un salaire, le
  révèle). Avec `config.pagination.cursor.encrypt = true`, les jetons sont
  chiffrés (AES-256-GCM, clé dérivée du même secret) : illisibles et
  infalsifiables. Le chiffrement exige un secret (`ListingKit::ConfigurationError`
  sinon) ; activer ou désactiver l'option invalide les jetons en cours.
- `config.pagination.cursor.digest` choisit le HMAC de la signature et de la
  dérivation des clés : `:sha256` (défaut), `:sha384` ou `:sha512` (par
  exemple pour une politique de conformité). La signature garde la première
  moitié du HMAC (16, 24 ou 32 octets). Changer de digest invalide les jetons
  en cours.
- Seules les colonnes et les expressions `sql:` sont acceptées comme tris ; un
  tri par lambda ou nom de scope lève `SortNotCursorableError`.
- Les `NULL` sont gérés : sans `nulls:`, ils suivent la place par défaut de
  la base (PostgreSQL : en fin en `asc` ; MySQL / SQLite : en tête), avec
  `nulls:` une place identique partout.
- Le modèle doit avoir une clé primaire (composite acceptée à partir de
  Rails 7.1), présente dans le `select` de la relation (erreur levée dès
  qu'un curseur doit être produit). Une colonne triée absente du `select`, ou
  une expression, est relue par une petite requête sur la clé primaire.
- `total_count` compte toute la relation filtrée, pas seulement ce qui suit
  le curseur. Changer le secret (ou `secret_key_base`) invalide les jetons en
  cours.
- Si des lignes ont été supprimées entre deux requêtes : un `prev_cursor` qui
  ne trouve plus une page complète renvoie la première page, un `next_cursor`
  qui ne trouve plus rien renvoie la dernière page (avec son `prev_cursor`).

**Performances** : sur PostgreSQL et SQLite, quand tous les critères sont des
colonnes `NOT NULL` (sans `nulls:`) triées dans le même sens, la page suivante
utilise une comparaison de tuples (`WHERE (price, id) > (12, 345)`) qu'un index
sur `(price, id)` sert directement. Sinon — expression `sql:`, colonne
nullable, directions mélangées, et toujours sur MySQL, qui n'utilise pas
l'index pour une comparaison de tuples — la gem développe la comparaison en
`OR` (avec `IS NULL` si besoin). `config.pagination.cursor.row_comparison`
règle ce choix : `:auto` (défaut, comme décrit), `true` (comparaison de tuples
partout où elle s'applique, MySQL compris) ou `false` (jamais). Pour une
expression, prévoir un index sur l'expression
(`CREATE INDEX … ON products (LOWER(title))`).

### Bornes des paramètres

- `page_size` est borné à `[1, max_page_size]` (`0` donne 1) ; une valeur non
  entière donne la taille par défaut. Un `paginate page_size:` supérieur au
  `max_page_size` global est ramené à ce maximum ; s'il dépasse un
  `max_page_size` déclaré dans le contrôleur ou un parent, `ArgumentError` à
  la déclaration.
- Un paramètre `filters` ou `sorting` qui n'est ni un hash ni un tableau, ou
  une entrée de tri sans `name`, est ignoré.
- `page_number` non entier ou inférieur à 1 donne 1 ; une page au-delà de la
  dernière renvoie une liste vide.

## Réponse

`listing_for` renvoie un `ListingKit::Result`. C'est **une collection des
enregistrements de la page** (`each`, `map`, `size`, `to_a`, `first`, `last`…)
qui porte aussi les métadonnées de page.

- `render json: listing_for(scope)` rend l'enveloppe avec les enregistrements
  (`as_json` ; ses options `only:`, `include:`… s'appliquent aux
  enregistrements, qu'un serializer d'enveloppe reçoit alors déjà en hashes).
  `to_h` renvoie l'enveloppe sans conversion JSON.
- `result.wrap(serialized)` place la sortie de ton propre serializer
  d'enregistrements dans l'enveloppe :

```ruby
def index
  products = listing_for(policy_scope(Product))
  render json: products.wrap(ProductResource.new(products).serializable_hash)
end
```

Lecteurs : `records`, `page_number`, `page_size`, `page_count`,
`total_count`, `has_next_page`, `next_cursor`, `prev_cursor` (nil quand la
valeur n'a pas de sens pour le mode, ou que `total` / `prev` est désactivé),
`cursor?`, et `page` (avec `total_enabled` / `prev_enabled`, ce que le
serializer par défaut utilise pour choisir ses clés).

### Forme de l'enveloppe

Un serializer d'enveloppe est un objet qui répond à `call(result)` et renvoie
un hash ; `result.records` contient les enregistrements, ou la sortie passée à
`wrap`.

```ruby
class ApiListingSerializer
  def self.call(result)
    { data: result.records,
      meta: { page: result.page_number, page_size: result.page_size, total: result.total_count,
              has_next_page: result.has_next_page, next_cursor: result.next_cursor }.compact }
  end
end

ListingKit.configure { |c| c.serializer = ApiListingSerializer }
# ou, dans un contrôleur (prioritaire, hérité) :
listing_serializer ApiListingSerializer
```

## Intégrations

La gem ne dépend d'aucune bibliothèque d'autorisation ou de sérialisation. Les
exemples Pundit, Alba et Blueprinter sont couverts par
`test/integrations_test.rb` ; les autres sont indicatifs.

### Autorisation (Pundit, Action Policy, CanCanCan)

L'autorisation restreint la relation **avant** `listing_for` ; filtres et tris
s'appliquent par-dessus sans pouvoir en sortir, et le total ou les curseurs
portent sur la relation restreinte.

```ruby
class ProductsController < ApplicationController
  include Pundit::Authorization
  after_action :verify_policy_scoped, only: :index

  def index
    render json: listing_for(policy_scope(Product))       # Pundit
    # listing_for(authorized_scope(Product.all))           # Action Policy
    # listing_for(Product.accessible_by(current_ability))  # CanCanCan
  end
end
```

Les scopes avec `joins`, `distinct` ou `select` sont supportés ; `group` ne
l'est pas. L'`order` du scope est remplacé par le tri de la gem.

### Sérialisation

Le `Result` se passe directement aux serializers d'enregistrements ;
`wrap` ajoute l'enveloppe. Mettre les `includes` sur la relation avant
`listing_for`.

```ruby
products = listing_for(scope)
render json: products.wrap(ProductResource.new(products).serializable_hash)                  # Alba
render json: products.wrap(ProductBlueprint.render_as_hash(products))                        # Blueprinter
render json: products.wrap(ActiveModelSerializers::SerializableResource.new(products).as_json)
```

Blueprinter ne traite comme collections que les classes configurées :
`Blueprinter.configuration.array_like_classes << ListingKit::Result` (ou
passer `products.to_a`).

Pour une enveloppe propre à l'application (plusieurs formats selon la version
d'API, clés supplémentaires…), lire les métadonnées du `Result` :

```ruby
products = listing_for(scope)
render json: { items: ItemSerializer.many(products), total: products.total_count }
```

(`total_count` exige `paginate total: true`.)

Avec Jbuilder ou une vue : `@products = listing_for(scope)`, puis itérer sur
`@products` et lire `@products.next_cursor`, `@products.total_count`…

## Configuration globale

```ruby
# config/initializers/listing_kit.rb
ListingKit.configure do |config|
  config.filtering do |f|
    f.param      = :filters
    f.undeclared = :raise        # ou :ignore
  end

  config.sorting do |s|
    s.param      = :sorting
    s.undeclared = :raise        # ou :ignore
    s.default    = nil           # nil : clé primaire asc ; false : aucun ; ou { created_at: :desc }
  end

  config.pagination do |p|
    p.mode            = :offset  # ou :cursor
    p.page_size       = 20
    p.max_page_size   = 100
    p.page_size_param = :page_size

    p.offset do |o|
      o.total             = false
      o.page_number_param = :page_number
    end

    p.cursor do |c|
      c.total  = false
      c.prev   = false
      c.param  = :cursor
      c.secret  = nil            # nil : secret_key_base de l'application Rails
      c.encrypt = false          # true : jetons chiffrés (illisibles), pas seulement signés
      c.digest  = :sha256        # ou :sha384, :sha512
      c.row_comparison = :auto   # comparaison de tuples : :auto (PostgreSQL/SQLite), true, false
    end
  end

  config.serializer = ListingKit::DefaultSerializer
end
```

Accès direct aussi possible (`ListingKit.config.pagination.cursor.prev = true`),
mais seul `configure` vérifie la cohérence `page_size ≤ max_page_size`.
Équivalents par contrôleur (prioritaires) : `filterable ..., undeclared:`,
`sortable ..., undeclared:, default:`, `paginate page_size:, max_page_size:,
mode:, total:, prev:`, `listing_serializer`. Les noms de paramètres HTTP et le
secret sont globaux uniquement.

## Erreurs

Erreurs dues à la requête — toutes héritent de `ListingKit::Error` et exposent
le nom fautif (`#name`, `nil` pour `InvalidCursorError`) ; la gem ne rend pas de réponse HTTP elle-même, un
`rescue_from ListingKit::Error` suffit :

`FilterNotAllowedError`, `FilterNotExistsError`, `SortNotAllowedError`,
`SortNotExistsError`, `SortNotCursorableError`, `InvalidFilterValueError`,
`InvalidCursorError`.

Erreurs de développement — `ArgumentError` :

- au chargement de la classe : nom qui n'est ni `Symbol` ni `String` (une
  lambda passée à `filterable` / `sortable`), plusieurs noms avec des
  options, `listing_filter` / `listing_sort` sans définition, lambda qui ne
  prend pas un argument, lambda combinée à `sql:` ou à une option, `sql:`
  vide, `joins:` / `type:` sans `sql:` dans le modèle, `type:` qui n'est ni
  un nom ni un objet type, `nulls:` autre que `:first` / `:last`,
  `undeclared:` invalide, clés de `default:` non déclarées, `page_size` /
  `max_page_size` non entier ≥ 1 ou `page_size` supérieur au `max_page_size`
  du contrôleur, mode ou booléen invalide, serializer sans `call` ;
- à la fin de `ListingKit.configure` : `page_size` supérieur à `max_page_size` ;
- à la première requête qui l'utilise : nom de scope inconnu ou privé, nom de
  `type:` inconnu, `type:` / `joins:` de contrôleur sans aucun `sql:`, modèle
  sans clé primaire ou clé primaire absente du `select` en mode curseur,
  chiffrement des jetons sans secret (`ListingKit::ConfigurationError`, une
  `ArgumentError`).

Attention : un `config.sorting.default` qui vise un nom inexistant lève
`SortNotExistsError` (une erreur de la famille `ListingKit::Error`, donc une
400 avec le `rescue_from` ci-dessus) à chaque requête sans tri ; idem
`SortNotCursorableError` pour un défaut par lambda en mode curseur. Les clés
de `config.sorting.default` ne sont pas vérifiées contre `sortable`.

## Référence des méthodes du contrôleur

Toutes `protected` (jamais exposées comme actions) :

| Méthode | Renvoie |
|---|---|
| `listing_for(relation)` | `Result` (filtres + tri + pagination) — `ListingKit::Controller` uniquement |
| `apply_filters(relation)` | relation filtrée |
| `apply_sorting(relation)` | relation triée (mode offset) |
| `sort_terms(relation)` | critères de tri résolus |
| `apply_pagination(relation)` | relation paginée selon le mode |
| `paginate_records(relation)` | `[enregistrements, ListingKit::Page]` selon le mode |
| `apply_offset_pagination` / `paginate_offset` | idem, mode offset |
| `apply_cursor_pagination` / `paginate_cursor` | idem, mode curseur |

En mode offset, les méthodes de pagination ne trient pas : appeler
`apply_sorting` avant. En mode curseur, elles ordonnent la relation elles-mêmes
(en remplaçant tout `order`), par clé primaire croissante si `Sorting` n'est
pas inclus. `listing_for` enchaîne tout correctement.

## Limites

- Les relations groupées (`group`) ne sont pas supportées.
- Les jointures `joins:` doivent être `belongs_to` / `has_one` : un `has_many`
  duplique les lignes (total et curseur faux).
- Avec une relation `distinct` et un tri `sql:` ou `nulls:`, la gem ajoute
  les expressions de tri au `SELECT` sous des alias `listing_kit_order_*` /
  `listing_kit_nulls_*` (PostgreSQL l'exige ; fait sur toutes les bases), qui
  apparaissent alors dans les attributs des enregistrements (les exclure dans
  le serializer d'enregistrements).
- Les jetons curseur ne sont signés que si un secret est disponible, et ne
  sont illisibles qu'avec `encrypt = true`.

## Développement

Dépendances d'exécution (gemspec) : `activesupport`, `actionpack`,
`activerecord`. Tout le reste (bases de données, minitest, Pundit, Alba,
Blueprinter…) est déclaré dans le groupe `development, test` des Gemfiles et
n'est jamais installé chez les applications qui utilisent la gem.

Les tests tournent sur SQLite (défaut), PostgreSQL et MySQL, les deux derniers
via Docker. SimpleCov mesure la couverture de `lib/` (lignes et branches) et
fait échouer la suite sous 100 % des lignes ou des branches, sur chaque base ; le rapport
est dans `coverage/index.html` (et en artefact de chaque job de CI) :

```bash
docker compose up -d                       # PostgreSQL 18 (5433), MySQL 9 (3307)
bundle install
bundle exec rake test                      # SQLite
DB=postgresql bundle exec rake test
DB=mysql bundle exec rake test
BUNDLE_GEMFILE=gemfiles/rails_7.0.gemfile bundle install
BUNDLE_GEMFILE=gemfiles/rails_7.0.gemfile bundle exec rake test
```

## Licence

MIT, voir [LICENSE](LICENSE).
