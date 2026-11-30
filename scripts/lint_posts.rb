#!/usr/bin/env ruby
# Post front matter linter
# Validates all posts under _posts/ against project rules.

require 'yaml'

ALLOWED_CATEGORIES = %w[dev_log study].freeze
TITLE_FORMAT = /\A.+ \(\d{4}\.\d{2}\.\d{2}\)\z/
CATEGORY_PATH_MAP = {
  'dev_log' => '_posts/devlog/',
  'study'   => '_posts/study/'
}.freeze

errors = []
warnings = []

Dir.glob('_posts/**/*.md').each do |file|
  content = File.read(file)
  match = content.match(/\A---\n(.+?\n)---/m)
  unless match
    errors << "#{file}: front matter not found"
    next
  end

  begin
    fm = YAML.safe_load(match[1])
  rescue => e
    errors << "#{file}: invalid YAML - #{e.message}"
    next
  end

  # title required
  if fm['title'].nil? || fm['title'].strip.empty?
    errors << "#{file}: title is required"
  end

  # title format: 제목 (YYYY.MM.DD)
  if fm['title'] && !fm['title'].match?(TITLE_FORMAT)
    errors << "#{file}: title must match format '제목 (YYYY.MM.DD)', got '#{fm['title']}'"
  end

  # categories required and must be allowed
  cats = fm['categories'] || []
  cats = [cats] if cats.is_a?(String)
  if cats.empty?
    errors << "#{file}: categories is required"
  else
    cats.each do |cat|
      unless ALLOWED_CATEGORIES.include?(cat)
        errors << "#{file}: invalid category '#{cat}', allowed: #{ALLOWED_CATEGORIES.join(', ')}"
      end
    end
  end

  # study posts must have tags
  if cats.include?('study')
    tags = fm['tags'] || []
    tags = [tags] if tags.is_a?(String)
    if tags.empty?
      errors << "#{file}: study posts must have at least one tag"
    end
  end

  # category-path consistency
  cats.each do |cat|
    expected_path = CATEGORY_PATH_MAP[cat]
    if expected_path && !file.start_with?(expected_path)
      errors << "#{file}: category '#{cat}' should be under '#{expected_path}'"
    end
  end

  # published: false warning
  if fm['published'] == false
    warnings << "#{file}: draft post (published: false)"
  end
end

warnings.each { |w| puts "WARNING: #{w}" }
errors.each { |e| puts "ERROR: #{e}" }

if errors.any?
  puts "\n#{errors.size} error(s) found."
  exit 1
else
  puts "\nAll posts passed lint checks."
  exit 0
end
