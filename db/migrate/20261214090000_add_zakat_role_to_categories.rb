class AddZakatRoleToCategories < ActiveRecord::Migration[8.1]
  def up
    add_column :categories, :zakat_role, :string
    add_check_constraint :categories, "zakat_role IN ('primary', 'legacy', 'unresolved')", name: "chk_categories_zakat_role"
    add_index :categories, :family_id, unique: true, where: "zakat_role = 'primary'",
      name: "index_categories_primary_zakat_per_family"

    # At cutover every supported locale resolved to this one exact name.
    # Preserve the old matches, even when the default appearance was edited.
    execute <<~SQL
      UPDATE categories
      SET zakat_role = CASE
        WHEN color = '#0f766e' AND lucide_icon = 'hand-coins' AND parent_id IS NULL THEN 'primary'
        ELSE 'unresolved'
      END
      WHERE name = 'Zakat'
    SQL
  end

  def down
    remove_index :categories, name: "index_categories_primary_zakat_per_family"
    remove_check_constraint :categories, name: "chk_categories_zakat_role"
    remove_column :categories, :zakat_role
  end
end
