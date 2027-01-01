# frozen_string_literal: true

class DiffProcessor
  MODELS = {
    "node" => Node,
    "way" => Way,
    "relation" => Relation
  }.freeze

  def initialize(changeset)
    @changeset = changeset
    @ids = { :node => {}, :way => {}, :relation => {} }
  end

  def placeholder_id(type, client_id)
    @ids[type.to_sym].fetch(client_id, client_id)
  end

  def process_element(action, type, model, client_id: nil, if_unused: false)
    model_class = MODELS.fetch(type)

    case action
    when "create"
      create(model_class, model, client_id)
    when "modify"
      modify(model_class, model, client_id)
    when "delete"
      delete(model_class, model, client_id, if_unused)
    else
      raise OSM::APIChangesetActionInvalid, action
    end
  end

  private

  def check_changeset(model)
    raise OSM::APIBadUserInput, "Changeset mismatch" unless model.changeset_id == @changeset.id
  end

  def create(model_class, model, client_id)
    # when this element is saved it gets a real ID, so record the mapping
    # for later elements that refer to this placeholder.
    check_changeset(model)

    model_sym = model_class.to_s.downcase.to_sym
    raise OSM::APIBadUserInput, "Placeholder IDs must be unique for created elements." if @ids[model_sym].include?(client_id)

    model.fix_placeholders!(@ids, client_id)
    model.create_with_history(@changeset.user)
    @ids[model_sym][client_id] = model.id

    { "type" => model_sym.to_s, "old_id" => client_id, "new_id" => model.id, "new_version" => model.version }
  end

  def modify(model_class, model, client_id)
    # placeholders may be used when a new element is immediately modified
    # later in the same osmChange message.
    check_changeset(model)

    model_sym = model_class.to_s.downcase.to_sym
    id = @ids[model_sym].fetch(client_id, client_id)

    model.fix_placeholders!(@ids)
    model.id = id
    old = model_class.find(id)
    old.update_from(model, @changeset.user)

    { "type" => model_sym.to_s, "old_id" => client_id, "new_id" => id, "new_version" => old.version }
  end

  def delete(model_class, model, client_id, if_unused)
    # delete requests are allowed to contain placeholders as well. resolve
    # those before looking up the persistent element to delete.
    check_changeset(model)

    model_sym = model_class.to_s.downcase.to_sym
    id = @ids[model_sym].fetch(client_id, client_id)

    model.fix_placeholders!(@ids)
    old = model_class.find(id)

    result = { "type" => model_sym.to_s, "old_id" => client_id }

    begin
      old.delete_with_history!(model, @changeset.user)
    rescue OSM::APIAlreadyDeletedError, OSM::APIPreconditionFailedError
      # an if-unused delete is allowed to fail if the element is already
      # deleted or is still referenced by another element.
      if if_unused
        result["new_id"] = old.id
        result["new_version"] = old.version
      else
        raise
      end
    end

    result
  end
end
