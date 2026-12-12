require "test_helper"

class DepositoriesControllerTest < ActionDispatch::IntegrationTest
  include AccountableResourceInterfaceTest

  setup do
    sign_in @user = users(:family_admin)
    @account = accounts(:depository)
  end

  test "updates discord summary settings" do
    patch depository_path(@account), params: { account: { discord_summary_enabled: "1", discord_summary_channel_id: "999" } }

    @account.reload
    assert @account.discord_summary_enabled
    assert_equal "999", @account.discord_summary_channel_id
  end
end
