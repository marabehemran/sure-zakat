require "test_helper"

class LayoutAccessibilityTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:family_admin)
  end

  test "application layout renders skip-link pointing at #main and a <main> with id=\"main\"" do
    get root_path
    assert_response :ok

    skip_text = I18n.t("layouts.application.skip_to_main")

    assert_select "a[href=\"#main\"]", text: skip_text
    assert_select "main#main"
  end

  test "settings layout renders skip-link pointing at #main and a <main> with id=\"main\"" do
    get settings_profile_path
    assert_response :ok

    skip_text = I18n.t("layouts.application.skip_to_main")

    assert_select "a[href=\"#main\"]", text: skip_text
    assert_select "main#main"
  end

  test "user menu links to Zakat for phones and hides it from the lg breakpoint up" do
    get root_path
    assert_response :ok

    # The menu renders in the mobile header and in the desktop sidebar; both
    # copies hide the link from `lg` up, where Zakat is in the sidebar.
    assert_select "[data-testid=user-menu] div.lg\\:hidden[data-testid=user-menu-zakat] a[href=?]", zakat_path,
                  text: I18n.t("layouts.application.nav.zakat"), minimum: 1
    assert_select "[data-testid=user-menu] a[href=?]", zakat_path do |links|
      links.each { |link| assert link.ancestors("div.lg\\:hidden").any?, "Zakat menu link must carry lg:hidden" }
    end
  end
end
