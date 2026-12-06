# YunTool

A third-party client for YunTech's student portal. It has no backend of its own: every feature reads data straight from YunTech's systems, through one of the data sources below.

## Data sources

**Scraper** (爬蟲):
A data source that fetches a portal HTML page and parses its DOM. Being phased out in favour of the two JSON sources.
_Avoid_: crawler, API (a scraper is not an API)

**Web JSON endpoint** (網頁 JSON 端點):
A JSON endpoint the YunTech website itself serves to its own pages, authenticated by the web-login cookie. Discovered by recording the website's network traffic.
_Avoid_: web API, AJAX endpoint

**App endpoint** (App 端點):
A `/api/...` endpoint of MobileAppService, the private backend of the official YunTech mobile app, authenticated by a Bearer token.
_Avoid_: mobile API, official API

**Kept scraper** (刻意保留的爬蟲):
A scraper left in place because its page has neither a web JSON endpoint nor an app endpoint.

## Authentication

**Web login** (網頁登入):
Signing in through YunTech SSO with a captcha, which yields the session cookie used by scrapers and web JSON endpoints.
_Avoid_: SSO login, captcha login

**App login** (App 登入):
Signing in through MobileAppService `/Token` without a captcha, which yields the Bearer token (the app credential) used by app endpoints.
_Avoid_: token login

**App credential** (應用程式憑證):
The Bearer token from app login, valid for about 90 days, renewable only by app login again.
_Avoid_: app token, API key

## Features

**Graduation review** (畢業審查):
The screen showing how many required and elective credits a student still lacks to graduate.
_Avoid_: graduation check; not the enrolment certificate

**Enrolment certificate** (在學證明):
The current-semester proof-of-enrolment PDF, fetched from an app endpoint.
_Avoid_: graduation certificate
