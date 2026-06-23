# frozen_string_literal: true

class Api::V1::CategoriesController < Api::V1::BaseController
  # Ensure proper scope authorization for read access
  before_action :ensure_read_scope

  def index
    family = current_resource_owner.family
    @categories = family.categories.alphabetically

    # Rails will automatically use app/views/api/v1/categories/index.json.jbuilder
    render :index
  rescue => e
    Rails.logger.error "CategoriesController error: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    render json: {
      error: "internal_server_error",
      message: "Error: #{e.message}"
    }, status: :internal_server_error
  end

  private

    def ensure_read_scope
      authorize_scope!(:read)
    end
end
