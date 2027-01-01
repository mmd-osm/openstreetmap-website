# frozen_string_literal: true

module JsonElementFields
  BOOLEAN_VALUES = [true, false].freeze

  module_function

  def integer(element, key, options = {})
    raise OSM::APIBadUserInput, "#{key} is required" unless element.key?(key)

    value = element[key]
    raise OSM::APIBadUserInput, "#{key} must be an integer" unless value.is_a?(Integer)

    minimum = options[:minimum]
    maximum = options[:maximum]
    raise OSM::APIBadUserInput, "#{key} is out of range" if minimum && value < minimum
    raise OSM::APIBadUserInput, "#{key} is out of range" if maximum && value > maximum

    if options[:positive]
      raise OSM::APIBadUserInput, "#{key} must be non-negative" if value.negative?
    elsif !options[:allow_negative] && value.zero?
      raise OSM::APIBadUserInput, "#{key} cannot be zero"
    end

    value
  end

  def number(element, key)
    raise OSM::APIBadUserInput, "#{key} is required" unless element.key?(key)

    value = element[key]
    raise OSM::APIBadUserInput, "#{key} must be a number" unless value.is_a?(Numeric)
    raise OSM::APIBadUserInput, "#{key} must be finite" unless value.finite?

    if key == "lat"
      raise OSM::APIBadUserInput, "Latitude is out of range" unless value.between?(-90, 90)
    else
      raise OSM::APIBadUserInput, "Longitude is out of range" unless value.between?(-180, 180)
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
