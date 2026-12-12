class Public::Api::V1::Portals::BaseController < PublicController
  include SwitchLocale

  before_action :show_plain_layout
  before_action :set_color_scheme
  before_action :set_global_config
  around_action :set_locale
  after_action :allow_iframe_requests
  after_action :disallow_search_indexing

  PORTAL_LAYOUTS = %w[classic documentation].freeze

  helper_method :portal_content_version, :portal_page_cacheable?

  private

  # ---- HTTP + fragment caching for public portal pages (ADnull) ----

  # Cache key that changes whenever any of the portal's published content changes,
  # so fragment caches and ETags self-invalidate on edits. Article view counts use
  # update_column and don't bump updated_at, so views won't bust the cache.
  def portal_content_version
    @portal_content_version ||= [
      @portal.cache_key_with_version,
      @portal.articles.published.maximum(:updated_at), @portal.articles.published.count,
      @portal.categories.maximum(:updated_at), @portal.categories.count
    ]
  end

  # Newest timestamp across the same content, used for Last-Modified so an
  # If-Modified-Since-only request can't get a false 304 after a sibling edit.
  def portal_content_last_modified
    [
      @portal.updated_at,
      @portal.articles.published.maximum(:updated_at),
      @portal.categories.maximum(:updated_at)
    ].compact.max
  end

  # Signed draft previews must never land in a shared cache.
  def portal_page_cacheable?
    !@is_internal_preview
  end

  # Conditional GET (304) for a portal page. Returns true when the response was
  # already answered as Not Modified. The ETag varies by content version and the
  # request variants (host, layout, theme, plain layout, locale) so representations
  # don't collide.
  def fresh_portal_page?(record)
    return false unless portal_page_cacheable?

    etag = [record, portal_content_version, request.host, request.variant, @theme_from_params, @is_plain_layout_enabled, @locale]
    !stale?(etag: etag, last_modified: portal_content_last_modified, public: true)
  end

  def canonical_url_for(path)
    return unless canonical_page?

    "#{@portal.help_center_url}#{path}"
  end

  def canonical_page?
    return false if @is_plain_layout_enabled || @is_internal_preview
    return false if @portal.search_indexing_disabled? || @article&.noindex?

    locale = @article ? @article.public_locale : @locale
    @portal.public_locale_codes.include?(locale)
  end

  def show_plain_layout
    @is_plain_layout_enabled = params[:show_plain_layout] == 'true'
  end

  def set_color_scheme
    @theme_from_params = params[:theme] if %w[dark light].include?(params[:theme])
  end

  def set_portal_layout
    @portal_layout = PORTAL_LAYOUTS.include?(@portal&.layout) ? @portal.layout : 'classic'
  end

  def set_view_variant
    request.variant = if @is_plain_layout_enabled
                        :plain
                      elsif @portal_layout == 'documentation'
                        :documentation
                      end
  end

  def portal
    @portal ||= Portal.find_by!(slug: params[:slug], archived: false)
  end

  def set_locale(&)
    switch_locale_with_portal(&) if params[:locale].present?
    switch_locale_with_article(&) if params[:article_slug].present?

    yield
  end

  def switch_locale_with_portal(&)
    # Keep @locale as the portal's own locale code (e.g. th_TH) for content queries,
    # while UI translations fall back to an available I18n locale (e.g. th).
    @locale = params[:locale]

    I18n.with_locale(validate_and_get_locale(@locale), &)
  end

  def switch_locale_with_article(&)
    article = Article.find_by(slug: params[:article_slug])
    Rails.logger.info "Article: not found for slug: #{params[:article_slug]}"
    render_404 && return if article.blank?

    @locale = if article.category.present?
                article.category.locale
              else
                article.locale
              end
    I18n.with_locale(validate_and_get_locale(@locale), &)
  end

  def allow_iframe_requests
    response.headers.delete('X-Frame-Options') if @is_plain_layout_enabled
  end

  def disallow_search_indexing
    response.headers['X-Robots-Tag'] = 'noindex' if @portal&.search_indexing_disabled? || @article&.noindex? || @is_internal_preview
  end

  def render_404
    portal
    # set_locale can render_404 before the child's set_view_variant runs; set it here so plain 404s stay chrome-less
    set_view_variant
    render 'public/api/v1/portals/error/404', status: :not_found
  end

  def set_global_config
    @global_config = GlobalConfig.get('LOGO_THUMBNAIL', 'BRAND_NAME', 'BRAND_URL', 'INSTALLATION_NAME')
  end
end
