# frozen_string_literal: true

require "test_helper"

class JsonDiffReaderTest < ActiveSupport::TestCase
  def test_invalid_json
    assert_raise(OSM::APIBadUserInput) do
      JsonDiffReader.new("{", create(:changeset))
    end
  end

  def test_payload_must_be_object
    assert_raise(OSM::APIBadUserInput) do
      JsonDiffReader.new("[]", create(:changeset)).commit
    end
  end

  def test_supported_version
    changeset = create(:changeset)

    assert_raise(OSM::APIBadUserInput) do
      JsonDiffReader.new({ "version" => "0.7", "osmChange" => [{}] }.to_json, changeset).commit
    end
  end

  def test_close_changeset_must_be_boolean
    changeset = create(:changeset)

    assert_raise(OSM::APIBadUserInput) do
      JsonDiffReader.new({ "version" => "0.6", "close_changeset" => "true", "osmChange" => [{}] }.to_json, changeset).commit
    end
  end

  def test_osm_change_must_be_non_empty_array
    changeset = create(:changeset)

    assert_raise(OSM::APIBadUserInput) do
      JsonDiffReader.new({ "version" => "0.6", "osmChange" => [] }.to_json, changeset).commit
    end
  end

  def test_element_must_be_object_and_type_must_be_known
    changeset = create(:changeset)

    assert_raise(OSM::APIBadUserInput) do
      JsonDiffReader.new({ "version" => "0.6", "osmChange" => ["bad"] }.to_json, changeset).commit
    end

    assert_raise(OSM::APIBadUserInput) do
      JsonDiffReader.new({ "version" => "0.6", "osmChange" => [{ "type" => "area", "visible" => true, "version" => 0 }] }.to_json, changeset).commit
    end
  end

  def test_if_unused_must_be_boolean_and_only_for_delete
    changeset = create(:changeset)

    assert_raise(OSM::APIBadUserInput) do
      JsonDiffReader.new({ "version" => "0.6", "osmChange" => [{ "type" => "node", "visible" => false, "version" => 1, "id" => 123, "changeset" => changeset.id, "if-unused" => "true" }] }.to_json, changeset).commit
    end

    assert_raise(OSM::APIBadUserInput) do
      JsonDiffReader.new({ "version" => "0.6", "osmChange" => [{ "type" => "node", "visible" => true, "version" => 1, "id" => 123, "changeset" => changeset.id, "lat" => 1, "lon" => 2, "if-unused" => true }] }.to_json, changeset).commit
    end
  end

  def test_build_model_dispatches_node_way_and_relation
    changeset = create(:changeset)
    reader = JsonDiffReader.new({ "version" => "0.6", "osmChange" => [] }.to_json, changeset)

    assert_instance_of Node, reader.build_model({ "type" => "node", "changeset" => changeset.id, "visible" => true, "version" => 0, "id" => -1, "lat" => 1, "lon" => 2 })
    assert_instance_of Way, reader.build_model({ "type" => "way", "changeset" => changeset.id, "visible" => true, "version" => 0, "id" => -2, "nodes" => [-1] })
    assert_instance_of Relation, reader.build_model({ "type" => "relation", "changeset" => changeset.id, "visible" => true, "version" => 0, "id" => -3, "members" => [] })
  end

  def test_commit_mixed_node_way_relation
    changeset = create(:changeset)
    payload = {
      "version" => "0.6",
      "osmChange" => [
        { "type" => "node", "visible" => true, "id" => -1, "lat" => 1, "lon" => 2, "version" => 0, "changeset" => changeset.id },
        { "type" => "way", "visible" => true, "id" => -2, "nodes" => [-1], "version" => 0, "changeset" => changeset.id },
        { "type" => "relation", "visible" => true, "id" => -3, "members" => [{ "type" => "Node", "ref" => -1 }, { "type" => "Way", "ref" => -2 }], "version" => 0, "changeset" => changeset.id }
      ]
    }

    reader = JsonDiffReader.new(payload.to_json, changeset)
    results = changeset.class.transaction { reader.commit }

    assert_equal %w[node way relation], results.pluck("type")
    assert_equal(-1, results[0]["old_id"])
    assert_equal(-2, results[1]["old_id"])
    assert_equal(-3, results[2]["old_id"])
  end

  def test_close_changeset_flag
    changeset = create(:changeset)
    reader = JsonDiffReader.new({ "version" => "0.6", "close_changeset" => true, "osmChange" => [{ "type" => "node", "visible" => true, "id" => -1, "lat" => 1, "lon" => 2, "version" => 0, "changeset" => changeset.id }] }.to_json, changeset)

    changeset.class.transaction { reader.commit }

    assert_predicate reader, :close_changeset?
  end

  def test_diff_result
    reader = JsonDiffReader.new({ "version" => "0.6", "osmChange" => [] }.to_json, create(:changeset))
    result = reader.diff_result([{ "type" => "node", "old_id" => -1, "new_id" => 123, "new_version" => 1 }])

    assert_equal "0.6", result["version"]
    assert_equal Settings.generator, result["generator"]
    assert_equal [{ "type" => "node", "old_id" => -1, "new_id" => 123, "new_version" => 1 }], result["diffResult"]
  end
end
