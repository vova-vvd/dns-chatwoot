# Usage (as chatwoot, from the app dir):
#   bin/rails runner deployment/adnull/resign_article_images.rb            # dry run
#   APPLY=1 bin/rails runner deployment/adnull/resign_article_images.rb    # write
# Back up first: pg_dump -d chatwoot_production -t articles -Fc > articles.dump
# Re-sign ActiveStorage links inside Help Center articles after SECRET_KEY_BASE rotation.
# The blob id is read from the (unverifiable) old signed id; a fresh signed id is generated.
APPLY = ENV["APPLY"] == "1"
RX = %r{/rails/active_storage/blobs/(redirect|proxy)/([A-Za-z0-9=_\-]+)--[0-9a-f]+/}
stats = Hash.new(0); missing = []
def blob_id_from(signed)
  data = JSON.parse(Base64.urlsafe_decode64(signed.split("--").first)) rescue JSON.parse(Base64.decode64(signed))
  msg = data.dig("_rails", "message") || data.dig("_rails", "data")
  v = msg.is_a?(String) ? (Marshal.load(Base64.decode64(msg)) rescue JSON.parse(Base64.decode64(msg)) rescue msg) : msg
  Integer(v)
end
ActiveRecord::Base.transaction do
  Article.find_each do |a|
    changed = false
    new_content = a.content.to_s.gsub(%r{/rails/active_storage/blobs/(redirect|proxy)/([A-Za-z0-9=_\-]+--[0-9a-f]+)/}) do
      kind, signed = $1, $2
      stats[:links] += 1
      begin
        id = blob_id_from(signed)
        blob = ActiveStorage::Blob.find_by(id: id)
        if blob.nil? then missing << [a.id, id, :no_blob]; next $& end
        missing << [a.id, id, :no_file] unless blob.service.exist?(blob.key)
        if ActiveStorage::Blob.find_signed(signed) then stats[:already_valid] += 1; next $& end
        stats[:resigned] += 1; changed = true
        "/rails/active_storage/blobs/#{kind}/#{blob.signed_id}/"
      rescue => e
        missing << [a.id, signed[0, 20], e.class.name]; $&
      end
    end
    if changed
      stats[:articles] += 1
      a.update_columns(content: new_content) if APPLY
    end
  end
  raise ActiveRecord::Rollback unless APPLY
end
puts "apply=#{APPLY} #{stats.inspect}"
puts "problems: #{missing.size}"; missing.first(10).each { |m| puts "  #{m.inspect}" }
