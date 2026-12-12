# Public crawler rules do not need application authentication or callbacks.
class RobotsController < ActionController::Base # rubocop:disable Rails/ApplicationController
  # Only the public Help Center portal is crawlable; dashboard, API and widget
  # (widget loads create contacts before rendering) stay excluded.
  def show
    render plain: "User-agent: *\nDisallow: /\nAllow: /hc/settings/\n", layout: false
  end
end
