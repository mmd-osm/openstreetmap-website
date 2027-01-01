# frozen_string_literal: true

module JsonElementFields
  BOOLEAN_VALUES = [true, false].freeze

  module_function

  def integer(element, key)
    raise OSM::APIBadUserInput, "#{key} is required" unless element.key?(key)

    value = element[key]
    raise OSM::APIBadUserInput, "#{key} must be an integer" unless value.is_a?(Integer)

    value
  end

  def number(element, key)
    raise OSM::APIBadUserInput, "#{key} is required" unless element.key?(key)

    value = element[key]
    raise OSM::APIBadUserInput, "#{key} must be a number" unless value.is_a?(Numeric)
    raise OSM::APIBadUserInput, "#{key} must be finite" unless value.finite?

    case key
    when "lat"
      raise OSM::APIBadUserInput, "Latitude is out of range" unless value.between?(-90, 90)
    when "lon"
      raise OSM::APIBadUserInput, "Longitude is out of range" unless value.between?(-180, 180)
    else
      raise OSM::APIBadUserInput, "Unknown coordinate key #{key}"
    end

    value
  end

  def action(element)
    raise OSM::APIBadUserInput, "visible is required" unless element.key?("visible")

    visible = element["visible"]
    raise OSM::APIBadUserInput, "visible must be a boolean" unless BOOLEAN_VALUES.include?(visible)

    version = integer(element, "version")
    raise OSM::APIBadUserInput, "version must be non-negative" if version.negative?

    if version.zero?
      raise OSM::APIBadUserInput, "Newly created elements must be visible" unless visible

      "create"
    elsif visible
      "modify"
    else
      "delete"
    end
  end

  def id(element, action)
    value = integer(element, "id")

    if action == "create"
      raise OSM::APIBadUserInput, "Created element IDs must be negative" if value >= 0
    elsif value.zero?
      raise OSM::APIBadUserInput, "ID for element cannot be zero"
    end

    value
  end

  def tags(element)
    values = element.fetch("tags", {})
    raise OSM::APIBadUserInput, "Tags must be an object" unless values.is_a?(Hash)

    values.to_h do |key, value|
      raise OSM::APIBadUserInput, "Tag keys must be non-empty strings" unless key.is_a?(String) && !key.empty?
      raise OSM::APIBadUserInput, "Tag keys are too long" if key.length > 255
      raise OSM::APIBadUserInput, "Tag values must be strings" unless value.is_a?(String)
      raise OSM::APIBadUserInput, "Tag values are too long" if value.length > 255

      [key, value]
    end
  end
end
