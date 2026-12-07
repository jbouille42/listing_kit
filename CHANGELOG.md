# Changelog

## 0.1.0 (non publiée)

Première version :

- `filterable` / `sortable` / `paginate` dans les contrôleurs, `listing_for`.
- Définitions dans le modèle : `listing_filter`, `listing_sort` (lambda, nom de
  scope, ou `sql:` / `joins:` / `type:` / `nulls:`), surchargeables par contrôleur.
- Pagination par offset (total optionnel) et par curseur keyset (jetons signés
  quand un secret est disponible, par défaut `secret_key_base`, chiffrement
  optionnel, digest SHA-256 / 384 / 512,
  `prev_cursor` et total optionnels, NULL gérés, retour aux pages extrêmes après
  suppressions).
- `listing_for` renvoie un `Result` utilisable comme collection ; `wrap` place
  la sortie d'un serializer d'enregistrements dans l'enveloppe.
- Configuration globale par sections, serializer d'enveloppe remplaçable.
- Rails 7.0 → 8.1, Ruby ≥ 3.2, testé sur SQLite, PostgreSQL et MySQL, avec une
  couverture de 100 % (lignes et branches) sur chaque base.
