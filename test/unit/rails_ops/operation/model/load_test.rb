require 'test_helper'

class RailsOps::Operation::Model::LoadTest < ActiveSupport::TestCase
  include TestHelper

  BASIC_OP = Class.new(RailsOps::Operation::Model::Load) do
    model Group
  end

  def test_basic
    g = Group.create
    op = BASIC_OP.new(id: g.id)
    assert_equal g, op.model
    assert_equal Group, op.model.class
  end

  def test_parent_op
    g = Group.create
    cls = Class.new(RailsOps::Operation::Model::Load) do
      model Group do
        # Nothing do do
      end
    end
    op = cls.new(id: g.id)
    assert_equal op, op.model.parent_op
  end

  def test_without_id
    assert_raises_with_message RuntimeError, 'Param :id must be given.' do
      BASIC_OP.new
    end
  end

  def test_not_found
    assert_raise ActiveRecord::RecordNotFound do
      BASIC_OP.new(id: 5)
    end
  end

  def test_other_model_id_field
    cls = Class.new(RailsOps::Operation::Model::Load) do
      model Group

      def model_id_field
        :name
      end
    end

    g = Group.create(name: 'g1')
    assert_equal g, cls.new(name: 'g1').model
  end

  def test_too_many_authorization_actions
    assert_raises_with_message ArgumentError, 'Too many arguments' do
      Class.new(RailsOps::Operation::Model::Load) do
        model Group
        load_model_authorization_action :read, :update
      end
    end
  end

  def test_model_authorization_action_not_permitted
    assert_raises_with_message RuntimeError, /Use `load_model_authorization_action` instead/ do
      Class.new(RailsOps::Operation::Model::Load) do
        model Group
        model_authorization_action :read, :update
      end
    end
  end

  def test_find_model_relation_default
    g = Group.create(name: 'default')
    op = BASIC_OP.new(id: g.id)
    assert_equal g, op.model
  end

  def test_find_model_relation_with_where
    g1 = Group.create(name: 'visible')
    g2 = Group.create(name: 'hidden')

    cls = Class.new(RailsOps::Operation::Model::Load) do
      model Group

      protected

      def find_model_relation
        Group.where(name: 'visible')
      end
    end

    assert_equal g1, cls.new(id: g1.id).model

    assert_raise ActiveRecord::RecordNotFound do
      cls.new(id: g2.id)
    end
  end

  def test_find_model_relation_with_joins
    g1 = Group.create(name: 'with_users')
    g2 = Group.create(name: 'empty')
    User.create(name: 'Alice', group: g1)

    cls = Class.new(RailsOps::Operation::Model::Load) do
      model Group

      protected

      def find_model_relation
        Group.joins(:users).where(users: { name: 'Alice' })
      end
    end

    assert_equal g1, cls.new(id: g1.id).model

    assert_raise ActiveRecord::RecordNotFound do
      cls.new(id: g2.id)
    end
  end

  def test_find_model_relation_preserves_model_extensions
    g = Group.create(name: 'test')

    cls = Class.new(RailsOps::Operation::Model::Load) do
      model Group do
        def custom_method
          'extended'
        end
      end

      protected

      def find_model_relation
        Group.where(name: 'test')
      end
    end

    op = cls.new(id: g.id)
    assert_equal 'extended', op.model.custom_method
    assert op.model.class < Group
    assert_not_equal Group, op.model.class
  end

  def test_lock_model_at_build_follows_global_config
    g = Group.create
    op = BASIC_OP.new(id: g.id)

    assert op.lock_model_at_build?
    assert op.send(:lock_relation, Group.all).lock_value

    with_lock_models_at_build(false) do
      assert_not op.lock_model_at_build?
      assert_not op.send(:lock_relation, Group.all).lock_value
    end
  end

  def test_lock_model_at_build_per_operation_overrides_global_config
    g = Group.create
    disabled = Class.new(BASIC_OP) { lock_model_at_build false }
    enabled = Class.new(BASIC_OP) { lock_model_at_build }

    assert_not disabled.new(id: g.id).lock_model_at_build?

    with_lock_models_at_build(false) do
      assert enabled.new(id: g.id).lock_model_at_build?
    end
  end

  def test_shared_lock_statement_per_adapter
    g = Group.create
    op = BASIC_OP.new(id: g.id)

    {
      'Mysql2'         => 'LOCK IN SHARE MODE',
      'Trilogy'        => 'LOCK IN SHARE MODE',
      'PostgreSQL'     => 'FOR SHARE',
      'OracleEnhanced' => true,
      'SQLite'         => true
    }.each do |adapter_name, lock_value|
      with_adapter_name(adapter_name) do
        assert_equal lock_value, op.send(:lock_relation, Group.all).lock_value, adapter_name
      end
    end
  end

  def test_shared_lock_statement_uses_connection_of_extended_model
    g = Group.create
    cls = Class.new(RailsOps::Operation::Model::Load) { model Group }
    op = cls.new(id: g.id)

    postgresql = Struct.new(:adapter_name).new('PostgreSQL')
    cls.model.define_singleton_method(:connection) { postgresql }

    begin
      assert_equal 'FOR SHARE', op.send(:lock_relation, Group.all).lock_value
    ensure
      cls.model.singleton_class.remove_method(:connection)
    end
  end

  private

  def with_adapter_name(name)
    connection = Group.connection
    connection.singleton_class.define_method(:adapter_name) { name }
    yield
  ensure
    connection.singleton_class.remove_method(:adapter_name)
  end

  def with_lock_models_at_build(value)
    previous = RailsOps.config.lock_models_at_build
    RailsOps.config.lock_models_at_build = value
    yield
  ensure
    RailsOps.config.lock_models_at_build = previous
  end
end
