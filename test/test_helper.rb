# frozen_string_literal: true

# Coverage of lib/ (lines and branches); the run fails below the minimums.
require "simplecov"
SimpleCov.start do
  enable_coverage :branch
  use_merging false # one result per run (database / Rails version), checked on its own
  add_filter "/test/"
  minimum_coverage line: 100, branch: 100
  command_name "#{ENV.fetch("DB", "sqlite")} / Rails #{Gem.loaded_specs["activerecord"]&.version}"
end

require "logger"
require "base64"
require "minitest/autorun"
require "active_record"
require "action_controller"
require "listing_kit"

DATABASE_URLS = {
  "sqlite" => "sqlite3::memory:",
  "postgresql" => "postgres://listing_kit:listing_kit@127.0.0.1:5433/listing_kit_test",
  "mysql" => "trilogy://listing_kit:listing_kit@127.0.0.1:3307/listing_kit_test"
}.freeze

if ENV["DB"] == "mysql" && ActiveRecord.version < Gem::Version.new("7.1")
  require "trilogy_adapter/connection"
  ActiveRecord::Base.public_send(:extend, TrilogyAdapter::Connection)
end

ActiveRecord::Base.establish_connection(ENV.fetch("DATABASE_URL") { DATABASE_URLS.fetch(ENV.fetch("DB", "sqlite")) })
ActiveRecord::Migration.verbose = false
ActiveRecord::Schema.define do
  create_table :categories, force: true do |t|
    t.string :label
    t.integer :parent_id
    t.integer :position
    t.timestamps precision: 6
  end

  create_table :product_categories, force: true do |t|
    t.string :label
  end

  create_table :products, force: true do |t|
    t.string :title
    t.decimal :price, precision: 10, scale: 2
    t.date :released_on
    t.date :created_on
    t.datetime :published_at, precision: 6
    t.integer :category_id
  end
end

class Category < ActiveRecord::Base
  extend ListingKit::Model

  listing_filter :search, ->(value) { where("label LIKE ?", "%#{value}%") }
  listing_sort :label, ->(direction) { order(Arel.sql("LOWER(label) #{direction == "desc" ? "DESC" : "ASC"}")) }
  listing_sort :popularity, ->(direction) { order(position: direction) }
end

class ProductCategory < ActiveRecord::Base; end

class Product < ActiveRecord::Base
  belongs_to :category, class_name: "ProductCategory", optional: true
end

module ListingKitTestHelpers
  def setup
    ListingKit.reset_config!
    Category.delete_all
    super
  end

  # Adapter-specific quoting for SQL assertions: q("categories.id").
  def q(name) = ActiveRecord::Base.connection.quote_table_name(name)

  def build_controller(klass, params = {})
    controller = klass.new
    controller.params = ActionController::Parameters.new(params)
    controller
  end

  def capture_sql
    queries = []
    callback = ->(*, payload) { queries << payload[:sql] unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    queries
  end
end

class Minitest::Test
  include ListingKitTestHelpers
end
