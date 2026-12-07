# frozen_string_literal: true

require "logger" # Rails 7.0 + concurrent-ruby >= 1.3.5 needs Logger loaded first
require "active_support"
require "active_support/concern"
require "active_support/core_ext/class/attribute"
require "active_support/core_ext/module/delegation"
require "active_support/core_ext/object/blank"
require "active_support/core_ext/object/json"
require "active_record"
require "action_controller"

require_relative "listing_kit/version"
require_relative "listing_kit/errors"
require_relative "listing_kit/default_serializer"
require_relative "listing_kit/configuration"
require_relative "listing_kit/definitions"
require_relative "listing_kit/filter_declaration"
require_relative "listing_kit/filter_value"
require_relative "listing_kit/filterer"
require_relative "listing_kit/filtering"
require_relative "listing_kit/sort_term"
require_relative "listing_kit/sort_sql"
require_relative "listing_kit/sort_declaration"
require_relative "listing_kit/model"
require_relative "listing_kit/sorter"
require_relative "listing_kit/sorting"
require_relative "listing_kit/page"
require_relative "listing_kit/cursor"
require_relative "listing_kit/cursor_paginator"
require_relative "listing_kit/pagination_options"
require_relative "listing_kit/offset_paginator"
require_relative "listing_kit/pagination_settings"
require_relative "listing_kit/offset_pagination"
require_relative "listing_kit/cursor_pagination"
require_relative "listing_kit/pagination"
require_relative "listing_kit/result"
require_relative "listing_kit/controller"

module ListingKit
  class << self
    def config
      @config ||= Configuration.new
    end

    def configure
      yield config
      config.validate!
    end

    def reset_config!
      @config = Configuration.new
    end

    # @api private — a scope name (Symbol) is called on the relation, a lambda
    # is evaluated in its context.
    def call_definition(relation, callable, argument)
      return relation.instance_exec(argument, &callable) unless callable.is_a?(Symbol)
      unless relation.respond_to?(callable)
        raise ArgumentError, "`#{callable}` is not a public scope or class method of #{relation.klass}"
      end

      relation.public_send(callable, argument)
    end

    # @api private — builds the paginators outside the controller so no helper
    # method is added to the application's controllers.
    def offset_paginator(controller, relation, options = PaginationOptions.new(controller.class, controller.params))
      OffsetPaginator.new(relation: relation, page_number: options.page_number,
                          page_size: options.page_size, total: options.total?)
    end

    # @api private — the paginator for the controller's mode.
    def paginator(controller, relation)
      options = PaginationOptions.new(controller.class, controller.params)
      if options.mode == :cursor
        cursor_paginator(controller, relation, options)
      else
        offset_paginator(controller, relation, options)
      end
    end

    # @api private
    def cursor_paginator(controller, relation, options = PaginationOptions.new(controller.class, controller.params))
      terms = controller.class.include?(Sorting) ? Sorter.new(controller.class, controller.params).terms(relation) : []
      CursorPaginator.new(relation: relation, terms: terms, page_size: options.page_size,
                          cursor: options.cursor, total: options.total?, prev: options.prev?)
    end
  end
end
