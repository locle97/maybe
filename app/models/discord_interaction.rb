class DiscordInteraction
  EPHEMERAL = 64

  def initialize(payload)
    @payload = payload
  end

  def response
    case @payload["type"]
    when 1 then { type: 1 }
    when 3 then handle_component
    when 5 then handle_modal
    else message("Unsupported interaction")
    end
  end

  private
    def data
      @payload["data"] || {}
    end

    def action_and_id
      data["custom_id"].to_s.split(":", 2)
    end

    def handle_component
      action, id = action_and_id
      return message("Unsupported interaction") unless %w[category skip note].include?(action)

      transaction = find_transaction(id)
      return message("Transaction not found") unless transaction

      send("handle_#{action}", transaction)
    end

    def handle_category(transaction)
      category = transaction.entry.account.family.categories.find_by(id: data["values"]&.first)
      return message("Category not found") unless category

      transaction.update!(category: category)
      transaction.lock_attr!(:category_id)
      update_message(transaction, :categorized)
    end

    def handle_skip(transaction)
      entry = transaction.entry
      entry.update!(excluded: true)
      entry.sync_account_later
      update_message(transaction, :skipped)
    end

    def handle_note(transaction)
      {
        type: 9,
        data: {
          custom_id: "note_modal:#{transaction.id}",
          title: "Add note",
          components: [ { type: 1, components: [
            { type: 4, custom_id: "note", label: "Note", style: 1, required: true, max_length: 200 }
          ] } ]
        }
      }
    end

    def handle_modal
      action, id = action_and_id
      return message("Unsupported interaction") unless action == "note_modal"

      transaction = find_transaction(id)
      return message("Transaction not found") unless transaction

      note = data.dig("components", 0, "components", 0, "value").to_s.strip
      if note.present?
        transaction.entry.update!(name: note)
        transaction.entry.lock_attr!(:name)
      end

      update_message(transaction, transaction.category ? :categorized : :pending)
    end

    def find_transaction(id)
      Transaction.find_by(id: id)
    end

    def update_message(transaction, state)
      { type: 7, data: DiscordTransactionMessage.new(transaction.reload, state: state).to_h }
    end

    def message(content)
      { type: 4, data: { content: content, flags: EPHEMERAL } }
    end
end
