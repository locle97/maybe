class DiscordDailySummaryJob < ApplicationJob
  queue_as :scheduled

  def perform
    discord = Provider::Discord.from_env
    return if discord.nil?

    Account.discord_summary_enabled.includes(:family).find_each do |account|
      send_summary(discord, account)
    end
  end

  private
    def send_summary(discord, account)
      date = Time.current.in_time_zone(account.family.timezone.presence || Time.zone).to_date
      payload = DiscordDailySummaryMessage.new(account, date: date).to_h

      discord.create_message(payload, channel_id: account.discord_summary_channel_id)
    rescue StandardError => e
      Rails.logger.error("Discord daily summary failed for account #{account.id}: #{e.message}")
    end
end
