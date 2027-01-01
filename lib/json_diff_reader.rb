# frozen_string_literal: true

require "json"

class JsonDiffReader
  ELEMENT_TYPES = %w[node way relation].freeze
  BOOLEAN_VALUES = [true, false].freeze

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

    @close_changeset = @data.fetch("close-changeset", false)
    raise OSM::APIBadUserInput, "close-changeset must be a boolean" unless BOOLEAN_VALUES.include?(@close_changeset)

    elements = @data["osmChange"]
    raise OSM::APIBadUserInput, "osmChange must be a non-empty array" unless elements.is_a?(Array) && elements.any?

    processor = DiffProcessor.new(@changeset)

    elements.filter_map do |element|
      action = action_for(element)
      type = element.fetch("type")
      model = build_model(element, action)
      client_id = integer(element, "id", :allow_negative => true, :minimum => -9_223_372_036_854_775_808, :maximum => 9_223_372_036_854_775_807)

      if action == "create"
        raise OSM::APIBadUserInput, "Created #{type} IDs must be negative" if client_id >= 0
      elsif client_id.zero?
        raise OSM::APIBadUserInput, "ID for #{type} cannot be zero"
      end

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

  private

  def action_for(element)
    raise OSM::APIBadUserInput, "osmChange entries must be objects" unless element.is_a?(Hash)

    type = element["type"]
    raise OSM::APIBadUserInput, "Unknown element type #{type}" unless ELEMENT_TYPES.include?(type)

    visible = element["visible"]
    raise OSM::APIBadUserInput, "visible must be a boolean" unless BOOLEAN_VALUES.include?(visible)

    version = integer(element, "version", :positive => true, :maximum => 4_294_967_295)

    if version.zero?
      raise OSM::APIBadUserInput, "Newly created elements must be visible" unless visible

      "create"
    elsif visible
      "modify"
    else
      "delete"
    end
  end

  def build_model(element, action)
    model_class = { "node" => Node, "way" => Way, "relation" => Relation }.fetch(element.fetch("type"))
    model_class.from_json(element, action)
  end

  def integer(object, key, options = {})
    JsonElementFields.integer(object, key, options)
  end
end
