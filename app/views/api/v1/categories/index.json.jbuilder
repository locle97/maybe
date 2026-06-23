# frozen_string_literal: true

json.categories @categories do |category|
  json.id category.id
  json.name category.name
  json.parent_id category.parent_id
  json.classification category.classification
  json.color category.color
  json.icon category.lucide_icon
  json.created_at category.created_at.iso8601
  json.updated_at category.updated_at.iso8601
end
