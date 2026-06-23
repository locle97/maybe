# frozen_string_literal: true

require "test_helper"

class Api::V1::CategoriesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin) # dylan_family user
    @other_family_user = users(:family_member)
    @other_family_user.update!(family: families(:empty))

    @oauth_app = Doorkeeper::Application.create!(
      name: "Test API App",
      redirect_uri: "https://example.com/callback",
      scopes: "read read_write"
    )
  end

  test "should require authentication" do
    get "/api/v1/categories"
    assert_response :unauthorized

    response_body = JSON.parse(response.body)
    assert_equal "unauthorized", response_body["error"]
  end

  test "should return user's family categories successfully" do
    access_token = Doorkeeper::AccessToken.create!(
      application: @oauth_app,
      resource_owner_id: @user.id,
      scopes: "read"
    )

    get "/api/v1/categories", params: {}, headers: {
      "Authorization" => "Bearer #{access_token.token}"
    }

    assert_response :success
    response_body = JSON.parse(response.body)

    # Should have a flat categories array and no pagination block
    assert response_body.key?("categories")
    assert response_body["categories"].is_a?(Array)
    assert_not response_body.key?("pagination")

    # All categories should belong to the user's family
    family_category_names = @user.family.categories.pluck(:name)
    response_body["categories"].each do |category|
      assert_includes family_category_names, category["name"]
    end
  end

  test "should not return other family's categories" do
    access_token = Doorkeeper::AccessToken.create!(
      application: @oauth_app,
      resource_owner_id: @other_family_user.id, # User from different family
      scopes: "read"
    )

    get "/api/v1/categories", params: {}, headers: {
      "Authorization" => "Bearer #{access_token.token}"
    }

    assert_response :success
    response_body = JSON.parse(response.body)

    # Should only return the empty family's own categories, never dylan_family's
    returned_names = response_body["categories"].map { |c| c["name"] }
    assert_not_includes returned_names, categories(:food_and_drink).name
    assert_includes returned_names, categories(:one).name
  end

  test "should sort categories alphabetically" do
    access_token = Doorkeeper::AccessToken.create!(
      application: @oauth_app,
      resource_owner_id: @user.id,
      scopes: "read"
    )

    get "/api/v1/categories", params: {}, headers: {
      "Authorization" => "Bearer #{access_token.token}"
    }

    assert_response :success
    response_body = JSON.parse(response.body)

    category_names = response_body["categories"].map { |c| c["name"] }
    assert_equal category_names.sort, category_names
  end

  test "should return proper category data structure" do
    access_token = Doorkeeper::AccessToken.create!(
      application: @oauth_app,
      resource_owner_id: @user.id,
      scopes: "read"
    )

    get "/api/v1/categories", params: {}, headers: {
      "Authorization" => "Bearer #{access_token.token}"
    }

    assert_response :success
    response_body = JSON.parse(response.body)

    assert response_body["categories"].length > 0

    category = response_body["categories"].find { |c| c["name"] == categories(:food_and_drink).name }
    assert_not_nil category

    required_fields = %w[id name parent_id classification color icon created_at updated_at]
    required_fields.each do |field|
      assert category.key?(field), "Category should have #{field} field"
    end

    assert category["id"].is_a?(String), "ID should be string (UUID)"
    assert category["name"].is_a?(String), "Name should be string"

    # Subcategory should expose its parent's id
    subcategory = response_body["categories"].find { |c| c["name"] == categories(:subcategory).name }
    assert_not_nil subcategory
    assert_equal categories(:food_and_drink).id, subcategory["parent_id"]
  end
end
