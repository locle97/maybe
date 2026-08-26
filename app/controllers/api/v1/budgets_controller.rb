# frozen_string_literal: true

class Api::V1::BudgetsController < Api::V1::BaseController
  # Ensure proper scope authorization for read access
  before_action :ensure_read_scope

  def index
    family = current_resource_owner.family
    @budgets = family.budgets.order(start_date: :desc)

    render :index
  rescue => e
    render_internal_error(e)
  end

  def show
    family = current_resource_owner.family
    @budget = find_or_build_budget(family, params[:month])
    return render_not_found if @budget.nil?

    render :show
  rescue Date::Error, ArgumentError
    render json: {
      error: "invalid_parameters",
      message: "Invalid month format. Expected e.g. 'jun-2025'."
    }, status: :unprocessable_entity
  rescue => e
    render_internal_error(e)
  end

  private

    def ensure_read_scope
      authorize_scope!(:read)
    end

    # Returns a persisted budget, an unpersisted (in-memory) budget for a valid
    # month with no row yet, or nil for a month outside the valid budget range.
    def find_or_build_budget(family, month_param)
      start_date = Budget.param_to_date(month_param) # raises on bad format
      return nil unless Budget.budget_date_valid?(start_date, family: family)

      family.budgets.find_by(start_date: start_date) || Budget.new(
        family: family,
        start_date: start_date,
        end_date: start_date.end_of_month,
        currency: family.currency
      )
    end

    def render_not_found
      render json: {
        error: "not_found",
        message: "No budget exists for the requested month"
      }, status: :not_found
    end

    def render_internal_error(e)
      Rails.logger.error "BudgetsController error: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")

      render json: {
        error: "internal_server_error",
        message: "Error: #{e.message}"
      }, status: :internal_server_error
    end
end
