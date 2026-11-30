---
title: "posts"
permalink: /posts/
layout: single
author_profile: true
sidebar:
  nav: "categories"
---
<div class="tags-expo">
  <div class="tags-expo-section">
    {% for cat in site.categories %}
    {% assign name = cat | first %}
    {% assign display_name = site.data.categories[name] | default: name %}
    {% assign posts = cat[1] %}
    <div class="category-section" data-category="{{ name | slugify }}">
    <h2 id="{{ name | slugify }}">{{ display_name }}</h2>

    {% assign has_tags = false %}
    {% for post in posts %}
      {% if post.tags.size > 0 %}{% assign has_tags = true %}{% break %}{% endif %}
    {% endfor %}

    {% if has_tags %}
      {% assign all_tags = "" %}
      {% for post in posts %}
        {% for t in post.tags %}
          {% unless all_tags contains t %}
            {% if all_tags == "" %}{% assign all_tags = t %}
            {% else %}{% assign all_tags = all_tags | append: "," | append: t %}{% endif %}
          {% endunless %}
        {% endfor %}
      {% endfor %}
      {% assign tag_list = all_tags | split: "," | sort %}

      {% for t in tag_list %}
      <div class="tag-section" data-tag="{{ name | slugify }}-{{ t | slugify }}">
      <h3 id="{{ name | slugify }}-{{ t | slugify }}">{{ t }}</h3>
      <ul class="tags-expo-posts">
        {% for post in posts %}
          {% if post.tags contains t %}
          <li>
            <a class="post-title" href="{{ site.baseurl }}{{ post.url }}">
              {{ post.title }}
              <small class="post-date">{{ post.date | date_to_string }}</small>
            </a>
          </li>
          {% endif %}
        {% endfor %}
      </ul>
      </div>
      {% endfor %}
    {% else %}
      <ul class="tags-expo-posts">
        {% for post in posts %}
        <li>
          <a class="post-title" href="{{ site.baseurl }}{{ post.url }}">
            {{ post.title }}
            <small class="post-date">{{ post.date | date_to_string }}</small>
          </a>
        </li>
        {% endfor %}
      </ul>
    {% endif %}
    </div>
    {% endfor %}
  </div>
</div>

<script>
function filterCategory() {
  var hash = window.location.hash.replace('#', '').replace(/_/g, '-');
  var categories = document.querySelectorAll('.category-section');
  var categoryNames = [];
  categories.forEach(function(s) { categoryNames.push(s.dataset.category); });

  var isTagHash = hash && categoryNames.indexOf(hash) === -1;
  var matchCategory = hash;
  if (isTagHash) {
    for (var i = 0; i < categoryNames.length; i++) {
      if (hash.indexOf(categoryNames[i] + '-') === 0) {
        matchCategory = categoryNames[i];
        break;
      }
    }
  }

  // Show/hide categories
  categories.forEach(function(section) {
    if (!hash || section.dataset.category === matchCategory) {
      section.style.display = '';
    } else {
      section.style.display = 'none';
    }
  });

  // Show/hide tag sections within category
  var tagSections = document.querySelectorAll('.tag-section');
  tagSections.forEach(function(section) {
    if (isTagHash) {
      section.style.display = section.dataset.tag === hash ? '' : 'none';
    } else {
      section.style.display = '';
    }
  });

  // Hide category h2 when filtering by tag
  categories.forEach(function(section) {
    var h2 = section.querySelector('h2');
    if (h2) h2.style.display = isTagHash ? 'none' : '';
  });

  window.scrollTo(0, 0);
}

window.addEventListener('hashchange', filterCategory);
document.addEventListener('DOMContentLoaded', function() {
  filterCategory();

  // Plain category links in sidebar
  document.querySelectorAll('.nav__list a[href*="/posts/#"]').forEach(function(link) {
    link.addEventListener('click', function(e) {
      var targetHash = this.href.split('#')[1];
      if (window.location.pathname === '/posts' || window.location.pathname === '/posts/') {
        e.preventDefault();
        window.location.hash = targetHash;
      }
    });
  });

  // Details toggle -> also apply hash filter
  document.querySelectorAll('.nav__tags-toggle').forEach(function(details) {
    details.addEventListener('toggle', function() {
      if (this.open) {
        var url = this.dataset.navUrl;
        if (url) {
          var hash = url.split('#')[1];
          if (hash && (window.location.pathname === '/posts' || window.location.pathname === '/posts/')) {
            window.location.hash = hash;
          }
        }
      }
    });
  });
});
</script>