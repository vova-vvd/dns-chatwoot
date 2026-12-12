require 'rails_helper'

RSpec.describe 'Public portal SEO and caching', type: :request do
  let!(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let!(:portal) do
    create(:portal, slug: 'seo-portal', account: account, name: 'ADnull - Help Center', page_title: 'Questions and Answers',
                    header_text: 'DNS AD blocker', custom_domain: 'www.example.com',
                    config: { allowed_locales: %w[en uk], default_locale: 'en', layout: 'classic',
                              locale_translations: { 'uk' => { 'name' => 'ADnull - Центр допомоги' } } })
  end
  let!(:category_en) { create(:category, name: 'Setup', portal: portal, account: account, locale: 'en', slug: 'setup') }
  let!(:category_uk) { create(:category, name: 'Налаштування', portal: portal, account: account, locale: 'uk', slug: 'setup') }
  let!(:article) do
    create(:article, category: category_en, portal: portal, account: account, author: agent, title: 'Router setup',
                     content: 'Configure the router DNS so every device in your home network blocks ads automatically.')
  end
  let!(:translated_article) do
    create(:article, category: category_uk, portal: portal, account: account, author: agent, title: 'Налаштування роутера',
                     associated_article_id: article.id)
  end

  let(:page) { Nokogiri::HTML5(response.body) }
  let(:hreflangs) { page.css('head link[rel="alternate"][hreflang]').map { |link| link['hreflang'] } }
  let(:json_ld_types) { page.css('head script[type="application/ld+json"]').map { |script| JSON.parse(script.text)['@type'] } }

  describe 'article page' do
    before { get "/hc/#{portal.slug}/articles/#{article.slug}" }

    it 'renders SEO title, description, hreflang and structured data' do
      expect(response).to have_http_status(:ok)
      expect(page.at_css('head title').text).to eq('Router setup | ADnull - Help Center')
      expect(page.at_css('head meta[name="description"]')['content']).to start_with('Configure the router DNS')
      expect(hreflangs).to contain_exactly('en', 'uk', 'x-default')
      expect(json_ld_types).to contain_exactly('TechArticle', 'BreadcrumbList')
      expect(page.css('head link[rel="canonical"]').size).to eq(1)
    end

    it 'answers a conditional GET with 304 until the content changes' do
      etag = response.headers['ETag']
      expect(etag).to be_present

      get "/hc/#{portal.slug}/articles/#{article.slug}", headers: { 'If-None-Match' => etag }
      expect(response).to have_http_status(:not_modified)

      article.update!(title: 'Router setup v2')
      get "/hc/#{portal.slug}/articles/#{article.slug}", headers: { 'If-None-Match' => etag }
      expect(response).to have_http_status(:ok)
    end
  end

  it 'never marks a signed draft preview as publicly cacheable' do
    draft = create(:article, category: category_en, portal: portal, account: account, author: agent, status: :draft)

    get "/hc/#{portal.slug}/articles/#{draft.slug}", params: { preview_token: draft.preview_token }

    expect(response).to have_http_status(:ok)
    expect(response.headers['ETag']).to be_nil
    expect(response.headers['Cache-Control'].to_s).not_to include('public')
  end

  it 'uses the localized portal name on the home page of another locale' do
    get "/hc/#{portal.slug}/uk"

    expect(response).to have_http_status(:ok)
    expect(page.at_css('head title').text).to eq('Questions and Answers | ADnull - Центр допомоги')
    expect(json_ld_types).to contain_exactly('WebSite', 'Organization')
  end

  it 'links category translations that share a slug' do
    get "/hc/#{portal.slug}/en/categories/setup"

    expect(response).to have_http_status(:ok)
    expect(hreflangs).to contain_exactly('en', 'uk', 'x-default')
  end

  it 'points the homepage link at the visitor locale' do
    portal.update!(homepage_link: 'https://adnull.com/')

    get "/hc/#{portal.slug}/uk"

    expect(page.css('a#header-action-button').map { |link| link['href'] }).to include('https://adnull.com/uk')
  end
end
