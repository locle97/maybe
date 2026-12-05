class DiscordNotifyTransactionJob < ApplicationJob
  queue_as :medium_priority

  def perform(transaction)
    discord = Provider::Discord.from_env
    return if discord.nil?

    discord.create_message(DiscordTransactionMessage.new(transaction).to_h)
  end
end
