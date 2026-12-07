# frozen_string_literal: true

module ListingKit
  module Controller
    extend ActiveSupport::Concern
    include Filtering
    include Sorting
    include Pagination

    included do
      class_attribute :listing_serializer_class, instance_accessor: false, instance_predicate: false, default: nil
    end

    class_methods do
      def listing_serializer(serializer)
        self.listing_serializer_class = Validation.serializer!(serializer)
      end
    end

    protected

    def listing_for(relation)
      options = PaginationOptions.new(self.class, params)
      relation = apply_filters(relation)
      records, page =
        if options.mode == :cursor
          # Cursor pagination orders the relation itself from the sort terms.
          ListingKit.cursor_paginator(self, relation, options).call
        else
          ListingKit.offset_paginator(self, apply_sorting(relation), options).call
        end
      Result.new(records: records, page: page,
                 serializer: self.class.listing_serializer_class || ListingKit.config.serializer)
    end
  end
end
