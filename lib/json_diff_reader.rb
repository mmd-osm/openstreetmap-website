# frozen_string_literal: true

require "json"

class JsonDiffReader
  ELEMENT_TYPES = %w[node way relation].freeze
  BOOLEAN_VALUES = [true, false].freeze
  MODELS = {
    "node" => Node,
    "way" => Way,
    "relation" => Relation
  }.freeze

  def initialize(data, changeset)
    @data = JSON.parse(data)
    @changeset = changeset
  rescue JSON::ParserError => e
    raise OSM::APIBadUserInput, "Invalid JSON: #{e.message}"
  end

  def close_changeset?
    @close_changeset
  end

  def commit
    raise OSM::APIBadUserInput, "JSON payload must be an object" unless @data.is_a?(Hash)
    raise OSM::APIBadUserInput, 'Unsupported version, expecting "0.6"' unless @data["version"] == "0.6"

    @close_changeset = @data.fetch("close_changeset", false)
    raise OSM::APIBadUserInput, "close_changeset must be a boolean" unless BOOLEAN_VALUES.include?(@close_changeset)

    elements = @data["osmChange"]
    raise OSM::APIBadUserInput, "osmChange must be a non-empty array" unless elements.is_a?(Array) && elements.any?

    processor = DiffProcessor.new(@changeset)

    elements.filter_map do |element|
      raise OSM::APIBadUserInput, "osmChange entries must be objects" unless element.is_a?(Hash)

      type = element["type"]
      raise OSM::APIBadUserInput, "Unknown element type #{type}" unless ELEMENT_TYPES.include?(type)

      action = JsonElementFields.action(element)
      model = build_model(element)
      client_id = JsonElementFields.id(element, action)

      if element.key?("if-unused")
        raise OSM::APIBadUserInput, "if-unused must be a boolean" unless BOOLEAN_VALUES.include?(element["if-unused"])
        raise OSM::APIBadUserInput, "if-unused is only allowed when deleting elements" unless action == "delete"
      end

      if_unused = element.fetch("if-unused", true)

      processor.process_element(action, type, model, :client_id => client_id, :if_unused => if_unused)
    end
  end

  def diff_result(diff_entries)
    { "version" => Settings.api_version,
      "generator" => Settings.generator,
      "diffResult" => diff_entries }
  end

  def build_model(element)
    model_class = MODELS.fetch(element.fetch("type"))
    model_class.from_json(element)
  end
end
