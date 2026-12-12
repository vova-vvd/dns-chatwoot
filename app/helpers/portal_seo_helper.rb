# SEO helpers for the public Help Center: titles, descriptions, hreflang
# alternates and breadcrumbs. URLs are built on top of upstream's
# Portal#help_center_url / #public_locale_codes and the article/category
# translation families, so draft locales and noindex articles stay excluded.
module PortalSeoHelper
  def seo_site_name(portal = @portal, locale = @locale)
    portal.localized_value('name', locale || portal.default_locale)
  end

  def seo_title(page_title, portal = @portal, locale = @locale)
    site = seo_site_name(portal, locale)
    return site if page_title.blank? || page_title == site

    "#{page_title} | #{site}"
  end

  def portal_page_url(portal, path)
    "#{portal.help_center_url}#{path}"
  end

  def seo_description(text, limit = 160)
    return if text.blank?

    plain = ChatwootMarkdownRenderer.new(text.to_s).render_markdown_to_plain_text
    plain.gsub(/\s+/, ' ').strip.truncate(limit, separator: ' ')
  end

  # ---- canonical paths (theme + plain layout always disabled for public SEO) ----

  def home_path_for(portal, locale)
    generate_home_link(portal.slug, locale, false, false)
  end

  def article_path_for(portal, article)
    generate_article_link(portal.slug, article.slug, false, false)
  end

  def category_path_for(portal, category)
    generate_category_link(
      portal_slug: portal.slug, category_locale: category.locale,
      category_slug: category.slug, theme: false, is_plain_layout_enabled: false
    )
  end

  # ---- hreflang alternates (public locales only) ----

  def portal_home_alternate_links(portal)
    portal.public_locale_codes.map do |locale|
      { hreflang: locale, href: portal_page_url(portal, home_path_for(portal, locale)) }
    end
  end

  def article_alternate_links(portal, article)
    public_locales = portal.public_locale_codes
    variants = article.translation_family.published.includes(:category).reject(&:noindex?)
    variants.select { |variant| public_locales.include?(variant.public_locale) }
            .uniq(&:public_locale)
            .map { |variant| { hreflang: variant.public_locale, href: portal_page_url(portal, article_path_for(portal, variant)) } }
  end

  def category_alternate_links(portal, category)
    public_locales = portal.public_locale_codes
    category_translation_variants(portal, category).select { |variant| public_locales.include?(variant.locale) }.map do |variant|
      { hreflang: variant.locale, href: portal_page_url(portal, category_path_for(portal, variant)) }
    end
  end

  # Translations are linked explicitly (associated_category_id, upstream
  # translation_family) or, as a fallback for imported data, by sharing the same
  # slug across locales. Explicit links take precedence per locale.
  def category_translation_variants(portal, category)
    candidates = category.translation_family.to_a + categories_by_slug(portal)[category.slug].to_a
    candidates.each_with_object({}) { |variant, by_locale| by_locale[variant.locale] ||= variant }.values
  end

  # Memoized per request so the sitemap doesn't fire a slug lookup per category.
  def categories_by_slug(portal)
    (@categories_by_slug ||= {})[portal.id] ||= portal.categories.group_by(&:slug)
  end

  # Links only when the page itself is indexable (upstream sets @canonical_url
  # only for public, indexable pages).
  def seo_alternates_for(alternates)
    @canonical_url.present? && alternates.size > 1 ? alternates : []
  end

  # ---- breadcrumbs ----

  def article_breadcrumb_items(portal, article)
    locale = article.public_locale || portal.default_locale
    items = [{ name: I18n.t('public_portal.common.home'), url: portal_page_url(portal, home_path_for(portal, locale)) }]
    items << { name: article.category.name, url: portal_page_url(portal, category_path_for(portal, article.category)) } if article.category
    items << { name: article.title, url: portal_page_url(portal, article_path_for(portal, article)) }
    items
  end

  def category_breadcrumb_items(portal, category)
    [
      { name: I18n.t('public_portal.common.home'), url: portal_page_url(portal, home_path_for(portal, category.locale)) },
      { name: category.name, url: portal_page_url(portal, category_path_for(portal, category)) }
    ]
  end

  # ---- ADnull: homepage link points at the site in the visitor's locale ----

  def portal_homepage_link(portal, locale = @locale)
    return if portal.homepage_link.blank?
    return portal.homepage_link if locale.blank?

    "#{portal.homepage_link.chomp('/')}/#{locale}"
  end
end
