# frozen_string_literal: true

##
# DiffReader reads OSM diffs and applies them to the database.
#
# Uses the streaming LibXML "Reader" interface to cut down on memory
# usage, so hopefully we can process fairly large diffs.
class DiffReader
  include LibXML

  XML_BOOLEAN_VALUES = %w[true false].freeze

  # maps each element type to the model class which handles it
  MODELS = {
    "node" => Node,
    "way" => Way,
    "relation" => Relation
  }.freeze

  ##
  # Construct a diff reader by giving it a bunch of XML +data+ to parse
  # in OsmChange format. All diffs must be limited to a single changeset
  # given in +changeset+.
  def initialize(data, changeset)
    @reader = XML::Reader.string(data)
    @changeset = changeset
    @close_changeset = false
    # document that's (re-)used to handle elements expanded out of the
    # diff processing stream.
    @doc = XML::Document.new
    @doc.root = XML::Node.new("osm")
  end

  ##
  # An element-block mapping for using the LibXML reader interface.
  #
  # Since a lot of LibXML reader usage is boilerplate iteration through
  # elements, it would be better to DRY and do this in a block. This
  # could also help with error handling...?
  def with_element
    # if the start element is empty then don't do any processing, as
    # there won't be any child elements to process!
    unless @reader.empty_element?
      # read the first element
      @reader.read

      while @reader.node_type != 15 # end element
        # because we read elements in DOM-style to reuse their DOM
        # parsing code, we don't always read an element on each pass
        # as the call to @reader.next in the innermost loop will take
        # care of that for us.
        if @reader.node_type == 1 # element
          name = @reader.name
          attributes = {}

          if @reader.has_attributes?
            attributes[@reader.name] = @reader.value while @reader.move_to_next_attribute == 1

            @reader.move_to_element
          end

          yield name, attributes
        else
          @reader.read
        end
      end
    end
    @reader.read
  end

  ##
  # An element-block mapping for using the LibXML reader interface.
  #
  # Since a lot of LibXML reader usage is boilerplate iteration through
  # elements, it would be better to DRY and do this in a block. This
  # could also help with error handling...?
  def with_model
    with_element do |model_name, _model_attributes|
      model = MODELS[model_name]
      if model.nil?
        raise OSM::APIBadUserInput, "Unexpected element type #{model_name}, " \
                                    "expected node, way or relation."
      end
      # new in libxml-ruby >= 2, expand returns an element not associated
      # with a document. this means that there's no encoding parameter,
      # which means basically nothing works.
      expanded = @reader.expand

      # expand returns nil if the XML is malformed before the element ends
      raise OSM::APIBadUserInput, "The XML of a #{model_name} element is incomplete or malformed." if expanded.nil?

      # create a new, empty document to hold this expanded node
      new_node = @doc.import(expanded)
      @doc.root << new_node

      raise OSM::APIBadXMLError.new(model, new_node, "ID attribute must be an integer") unless new_node["id"]&.match?(/\A[+-]?\d+\z/)

      yield model, new_node
      @reader.next

      # remove element from doc - it will be garbage collected and the
      # rest of the document is re-used in the next iteration.
      @doc.root.child.remove!
    end
  end

  ##
  # Checks a few invariants. Others are checked in the model methods
  # such as save_ and delete_with_history.
  def check(model, xml, new)
    raise OSM::APIBadXMLError.new(model, xml) if new.nil?
    raise OSM::APIChangesetMismatchError.new(new.changeset_id, @changeset.id) unless new.changeset_id == @changeset.id
  end

  ##
  # Consume the XML diff and try to commit it to the database. This code
  # is *not* transactional, so code which calls it should ensure that the
  # appropriate transaction block is in place.
  #
  # On a failure to meet preconditions (e.g: optimistic locking fails)
  # an exception subclassing OSM::APIError will be thrown.
  def close_changeset?
    @close_changeset
  end

  def commit
    # data structure used for mapping placeholder IDs to real IDs
    processor = DiffProcessor.new(@changeset)

    # take the first element and check that it is an osmChange element
    @reader.read
    raise OSM::APIBadUserInput, "Document element should be 'osmChange'." if @reader.name != "osmChange"

    if @reader.has_attributes?
      while @reader.move_to_next_attribute == 1
        next unless @reader.name == "close_changeset"

        raise OSM::APIBadUserInput, "close_changeset must be true or false" unless XML_BOOLEAN_VALUES.include?(@reader.value)

        @close_changeset = @reader.value == "true"
      end
      @reader.move_to_element
    end

    result = OSM::API.new.xml_doc
    result.root.name = "diffResult"

    # loop at the top level, within the <osmChange> element
    with_element do |action_name, action_attributes|
      case action_name
      when "create"
        # create a new element. this code is agnostic of the element type
        # because all the elements support the methods that we're using.
        with_model do |model, xml|
          new = model.from_xml_node(xml, :create => true)
          check(model, xml, new)

          # when this element is saved it will get a new ID, so save the mapping
          # that is needed by later elements in the diff.
          # check if the placeholder ID has been given before and throw
          # an exception if it has - we can't create the same element twice.
          placeholder_id = xml["id"].to_i
          diff_entry = processor.process_element("create", model.to_s.downcase, new, :client_id => placeholder_id)

          # add the result to the document we're building for return.
          xml_result = XML::Node.new model.to_s.downcase
          xml_result["old_id"] = diff_entry["old_id"].to_s
          xml_result["new_id"] = diff_entry["new_id"].to_s
          xml_result["new_version"] = diff_entry["new_version"].to_s
          result.root << xml_result
        end

      when "modify"
        # modify an existing element. again, this code doesn't directly deal
        # with types, but uses duck typing to handle them transparently.
        with_model do |model, xml|
          # get the new element from the XML payload
          new = model.from_xml_node(xml, :create => false)
          check(model, xml, new)

          # if the ID is a placeholder then the processor maps it to the real ID.
          diff_entry = processor.process_element("modify", model.to_s.downcase, new, :client_id => new.id)

          xml_result = XML::Node.new model.to_s.downcase
          xml_result["old_id"] = diff_entry["old_id"].to_s
          xml_result["new_id"] = diff_entry["new_id"].to_s
          # version is updated in "old" through the update, so we must not
          # return new.version here but old.version!
          xml_result["new_version"] = diff_entry["new_version"].to_s
          result.root << xml_result
        end

      when "delete"
        # delete action. this takes a payload in API 0.6, so we need to do
        # most of the same checks that are done for the modify.
        with_model do |model, xml|
          # delete doesn't have to contain a full payload, according to
          # the wiki docs, so we just extract the things we need.
          new_id = xml["id"].to_i

          # if the ID is a placeholder then map it to the real ID.
          id = processor.placeholder_id(model.to_s.downcase, new_id)

          # build the "new" element by modifying the existing one
          new = model.find(id)
          new.changeset_id = xml["changeset"].to_i
          new.version = xml["version"].to_i
          check(model, xml, new)

          # can a delete have placeholders under any circumstances?
          # if a way is modified, then deleted is that a valid diff?

          diff_entry = processor.process_element("delete", model.to_s.downcase, new, :client_id => new_id, :if_unused => action_attributes["if-unused"])

          # oh, the irony... the "new" element actually contains the "old" ID
          # a better name would have been client/server, but anyway...

          xml_result = XML::Node.new model.to_s.downcase
          xml_result["old_id"] = diff_entry["old_id"].to_s
          if diff_entry["new_id"]
            xml_result["new_id"] = diff_entry["new_id"].to_s
            xml_result["new_version"] = diff_entry["new_version"].to_s
          end

          result.root << xml_result
        end

      else
        # no other actions to choose from, so it must be the users fault!
        raise OSM::APIChangesetActionInvalid, action_name
      end
    end

    # return the XML document to be rendered back to the client
    result
  end
end
