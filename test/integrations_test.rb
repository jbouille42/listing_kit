# frozen_string_literal: true

require "test_helper"
require "rack/mock"
require "pundit"
require "alba"
require "blueprinter"

# End-to-end requests through real controller actions, with an authorization
# library (Pundit) and serialization libraries (Alba, Blueprinter).
class IntegrationsTest < Minitest::Test
  class ProductPolicy
    class Scope
      def initialize(user, scope)
        @user = user
        @scope = scope
      end

      # Only the user's category, with an order the listing must replace.
      def resolve = @scope.joins(:category).where(product_categories: { label: @user }).order(title: :desc)
    end
  end

  class ProductResource
    include Alba::Resource
    attributes :id, :title
  end

  # Blueprinter only treats configured classes as collections.
  Blueprinter.configuration.array_like_classes << ListingKit::Result unless Blueprinter.configuration.array_like_classes.include?(ListingKit::Result)

  class ProductBlueprint < Blueprinter::Base
    identifier :id
    field :title
  end

  class BaseController < ActionController::API
    include Pundit::Authorization
    include ListingKit::Controller
    after_action :verify_policy_scoped

    filterable :title
    sortable :id, :title, :price
    paginate page_size: 2, total: true

    def current_user = "alpha"
    def policy_scope(scope) = super(scope, policy_scope_class: ProductPolicy::Scope)
  end

  class AlbaController < BaseController
    def index
      products = listing_for(policy_scope(Product))
      render json: products.wrap(ProductResource.new(products).serializable_hash)
    end
  end

  class BlueprinterController < BaseController
    paginate mode: :cursor

    def index
      products = listing_for(policy_scope(Product))
      render json: products.wrap(ProductBlueprint.render_as_hash(products))
    end
  end

  class EnvelopeController < BaseController
    listing_serializer ->(result) { { data: ProductResource.new(result.records).serializable_hash, meta: { total: result.total_count } } }

    def index
      render json: listing_for(policy_scope(Product))
    end
  end

  class UnscopedController < BaseController
    def index
      render json: listing_for(Product.all)
    end
  end

  def setup
    super
    Product.delete_all
    ProductCategory.delete_all
    alpha = ProductCategory.create!(label: "alpha")
    zeta = ProductCategory.create!(label: "zeta")
    @mine = %w[kiwi apple fig].map { |t| Product.create!(title: t, price: t.size, category: alpha) }
    @other = Product.create!(title: "banana", price: 1, category: zeta)
  end

  def get(controller, query = "")
    env = Rack::MockRequest.env_for("/products?#{query}")
    status, _headers, body = controller.action(:index).call(env)
    payload = +""
    body.each { payload << _1 }
    [status, JSON.parse(payload)]
  end

  def test_pundit_scope_with_offset_listing_and_alba
    status, json = get(AlbaController, "sorting[][name]=title&page_size=2")
    assert_equal 200, status
    assert_equal %w[page_number page_size page_count total_count list], json.keys
    assert_equal 3, json["total_count"]
    assert_equal [{ "id" => @mine[1].id, "title" => "apple" }, { "id" => @mine[2].id, "title" => "fig" }], json["list"]
  end

  def test_filters_cannot_escape_the_policy_scope
    _, json = get(AlbaController, "filters[title]=banana")
    assert_equal 0, json["total_count"]
    assert_empty json["list"]
  end

  def test_pundit_scope_with_cursor_listing_and_blueprinter
    _, first = get(BlueprinterController, "sorting[][name]=price&sorting[][direction]=desc")
    _, second = get(BlueprinterController,
                    "sorting[][name]=price&sorting[][direction]=desc&cursor=#{Rack::Utils.escape(first["next_cursor"])}")
    titles = (first["list"] + second["list"]).map { _1["title"] }
    assert_equal %w[apple kiwi fig], titles # price = title length, descending
    assert_nil second["next_cursor"]
  end

  def test_custom_envelope_with_alba
    _, json = get(EnvelopeController)
    assert_equal({ "total" => 3 }, json["meta"])
    assert_equal @mine.first(2).map(&:id), json["data"].map { _1["id"] } # default: primary key, page of 2
  end

  def test_verify_policy_scoped_still_guards_actions
    assert_raises(Pundit::PolicyScopingNotPerformedError) { get(UnscopedController) }
  end
end
