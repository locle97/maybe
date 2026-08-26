# frozen_string_literal: true

require "test_helper"

class Api::V1::BudgetsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin) # dylan_family user
    @other_family_user = users(:family_member)
    @other_family_user.update!(family: families(:empty))

    @oauth_app = Doorkeeper::Application.create!(
      name: "Test API App",
      redirect_uri: "https://example.com/callback",
      scopes: "read read_write"
    )

    @budget = budgets(:one) # dylan_family, current month
  end

  def read_token(user = @user)
    Doorkeeper::AccessToken.create!(
      application: @oauth_app,
      resource_owner_id: user.id,
      scopes: "read"
    ).token
  end

  def auth_headers(user = @user)
    { "Authorization" => "Bearer #{read_token(user)}" }
  end

  # --- Authentication ---------------------------------------------------------

  test "index requires authentication" do
    get "/api/v1/budgets"
    assert_response :unauthorized
    assert_equal "unauthorized", JSON.parse(response.body)["error"]
  end

  test "show requires authentication" do
    get "/api/v1/budgets/#{@budget.to_param}"
    assert_response :unauthorized
    assert_equal "unauthorized", JSON.parse(response.body)["error"]
  end

  # --- Index ------------------------------------------------------------------

  test "index returns the family's budgets newest first with no pagination" do
    get "/api/v1/budgets", headers: auth_headers

    assert_response :success
    body = JSON.parse(response.body)

    assert body.key?("budgets")
    assert body["budgets"].is_a?(Array)
    assert_not body.key?("pagination")

    months = body["budgets"].map { |b| b["month"] }
    assert_includes months, @budget.to_param

    start_dates = body["budgets"].map { |b| b["start_date"] }
    assert_equal start_dates.sort.reverse, start_dates
  end

  test "index does not return another family's budgets" do
    get "/api/v1/budgets", headers: auth_headers(@other_family_user)

    assert_response :success
    body = JSON.parse(response.body)

    months = body["budgets"].map { |b| b["month"] }
    assert_not_includes months, @budget.to_param
  end

  # --- Show (persisted) -------------------------------------------------------

  test "show returns a persisted budget with money objects" do
    get "/api/v1/budgets/#{@budget.to_param}", headers: auth_headers

    assert_response :success
    body = JSON.parse(response.body)

    assert_equal @budget.id, body["id"]
    assert_equal @budget.to_param, body["month"]
    assert_equal true, body["initialized"]

    assert body["budgeted_spending"].is_a?(Hash)
    assert body["budgeted_spending"].key?("amount")
    assert body["budgeted_spending"].key?("currency")
    assert body["budgeted_spending"].key?("formatted")

    assert body.key?("budget_categories")
    assert body["budget_categories"].is_a?(Array)
  end

  # --- Show (unpersisted / empty month) --------------------------------------

  test "show returns an unpersisted budget for a valid month with no row" do
    empty_month = Budget.date_to_param(Date.current.last_month)

    get "/api/v1/budgets/#{empty_month}", headers: auth_headers

    assert_response :success
    body = JSON.parse(response.body)

    assert_nil body["id"]
    assert_equal empty_month, body["month"]
    assert_equal false, body["initialized"]

    # Allocation fields are null until a budget is set...
    assert_nil body["budgeted_spending"]
    assert_nil body["available_to_spend"]

    # ...but actuals are still computed for the month
    assert body["actual_spending"].is_a?(Hash)

    # In-memory budget still exposes an expense-category breakdown
    assert body["budget_categories"].is_a?(Array)
    assert body["budget_categories"].any?
    assert_nil body["budget_categories"].first["budgeted_spending"]
    assert body["budget_categories"].first["actual_spending"].is_a?(Hash)
  end

  test "show returns 404 for a month outside the valid budget range" do
    future_month = Budget.date_to_param(Date.current + 2.months)

    get "/api/v1/budgets/#{future_month}", headers: auth_headers

    assert_response :not_found
    assert_equal "not_found", JSON.parse(response.body)["error"]
  end

  test "show returns 422 for an unparseable month" do
    get "/api/v1/budgets/not-a-month", headers: auth_headers

    assert_response :unprocessable_entity
    assert_equal "invalid_parameters", JSON.parse(response.body)["error"]
  end
end
