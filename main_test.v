module main

import net.http
import os
import veb

fn test_restored_home_and_preview_stats_routes() {
	mut app := new_app(Config{})!
	home := veb.render_request[App, Context](mut app, http.Request{ url: '/' })!
	assert home.res.status() == .ok
	assert home.res.body.contains('A completely new browser engine built')
	assert home.res.body.contains('/assets/hero-chatgpt.png?v=')
	assert home.res.body.contains('/assets/screen1.png?v=')
	assert home.res.body.contains('/assets/favicon-32.png?v=')
	assert home.res.body.contains('/assets/vox-logo.png?v=')
	assert !home.res.body.contains('googletagmanager')
	assert !home.res.body.contains('gtag(')
	assert home.res.header.get(.set_cookie) == none
	assert (home.res.header.get(.cache_control) or { '' }) == 'no-store'
	for method in [http.Method.get, .post] {
		stats := veb.render_request[App, Context](mut app, http.Request{
			method: method
			url:    '/stats228?day=2026-10-30&days=7'
		})!
		assert stats.res.status() == .service_unavailable
		assert stats.res.body.contains('VOX_DB_CONNINFO')
		assert (stats.res.header.get(.cache_control) or { '' }) == 'no-store'
	}
	missing := veb.render_request[App, Context](mut app, http.Request{ url: '/missing' })!
	assert missing.res.status() == .not_found
}

fn test_static_assets_are_served_without_exposing_source_archive() {
	mut app := new_app(Config{})!
	for asset in ['style.css', 'screen1.png', 'hero-chatgpt.png', 'favicon-32.png', 'vox-logo.png'] {
		ctx := veb.render_request[App, Context](mut app, http.Request{
			url: '/assets/${asset}'
		})!
		assert ctx.res.status() == .ok
	}
	for path in ['/archive/index-20240104.html', '/main.v', '/v.mod'] {
		ctx := veb.render_request[App, Context](mut app, http.Request{ url: path })!
		assert ctx.res.status() == .not_found
	}
}

fn test_version_endpoint() {
	mut app := new_app(Config{})!
	ctx := veb.render_request[App, Context](mut app, http.Request{ url: '/version' })!
	assert ctx.res.status() == .ok
	assert ctx.res.body == '0.1.0'
	assert (ctx.res.header.get(.cache_control) or { '' }) == 'no-store'
}

fn test_version_endpoint_serves_the_published_release_file() {
	path := os.join_path(os.vtmp_dir(), 'vox-website-version-${os.getpid()}')
	defer {
		os.rm(path) or {}
	}
	mut app := new_app(Config{
		version_file: path
	})!
	for content, expected in {
		'0.1.1\n':    '0.1.1'
		'0.2.0':      '0.2.0'
		'':           '0.1.0'
		'<script>\n': '0.1.0'
		'1.2.3.4':    '0.1.0'
		'0..1':       '0.1.0'
	} {
		os.write_file(path, content)!
		ctx := veb.render_request[App, Context](mut app, http.Request{ url: '/version' })!
		assert ctx.res.body == expected
	}
	os.rm(path)!
	ctx := veb.render_request[App, Context](mut app, http.Request{ url: '/version' })!
	assert ctx.res.body == '0.1.0'
}

fn test_macos_download_follows_the_published_release() {
	mut app := new_app(Config{})!
	home := veb.render_request[App, Context](mut app, http.Request{ url: '/' })!
	assert home.res.body.contains('href="/download/macos"')
	assert !home.res.body.contains('.dmg')
	unpublished := veb.render_request[App, Context](mut app, http.Request{ url: '/download/macos' })!
	assert unpublished.res.status() == .found
	assert (unpublished.res.header.get(.location) or { '' }) == 'https://github.com/vox-browser/vox/releases/latest'
	path := os.join_path(os.vtmp_dir(), 'vox-website-download-${os.getpid()}')
	defer {
		os.rm(path) or {}
	}
	os.write_file(path, '0.1.1\n')!
	mut published := new_app(Config{
		version_file: path
	})!
	for method in [http.Method.get, .head] {
		ctx := veb.render_request[App, Context](mut published, http.Request{
			method: method
			url:    '/download/macos'
		})!
		assert ctx.res.status() == .found
		assert (ctx.res.header.get(.location) or { '' }) == 'https://github.com/vox-browser/vox/releases/download/0.1.1/Vox-0.1.1-arm64.dmg'
		assert (ctx.res.header.get(.cache_control) or { '' }) == 'no-store'
	}
	for version in ['0.1.5', '0.1.6'] {
		os.write_file(path, version + '\n')!
		ctx := veb.render_request[App, Context](mut published, http.Request{
			method: .head
			url:    '/download/macos'
		})!
		assert ctx.res.status() == .found
		assert (ctx.res.header.get(.location) or { '' }) == '${releases_url}/download/${version}/Vox-${version}-macos-arm64.dmg'
	}
}

fn test_macos_download_button_shows_the_published_dmg_size() {
	assert format_download_size(88_943_712) == '89 MB'
	path := os.join_path(os.vtmp_dir(), 'vox-website-size-${os.getpid()}')
	defer {
		os.rm(path) or {}
	}
	os.write_file(path, '0.1.1\n')!
	mut app := new_app(Config{
		version_file: path
	})!
	// A known size renders without a lookup; an unknown one is left out.
	app.download_size.version = '0.1.1'
	app.download_size.bytes = {
		dmg_name('0.1.1'): i64(88_943_712)
	}
	home := veb.render_request[App, Context](mut app, http.Request{ url: '/' })!
	assert home.res.body.contains('Download for macOS<span class="download-button__size">89 MB</span>')
	assert !home.res.body.contains(download_size_marker)
	mut unpublished := new_app(Config{})!
	plain := veb.render_request[App, Context](mut unpublished, http.Request{ url: '/' })!
	assert plain.res.body.contains('Download for macOS</a>')
	assert !plain.res.body.contains(download_size_marker)
}

fn test_port_validation() {
	assert listen_port('8080')! == 8080
	for value in ['', 'invalid', '0', '-1', '65536'] {
		if port := listen_port(value) {
			assert false, 'Unexpectedly accepted port ${port}'
		}
	}
}

fn test_linux_download_architecture_and_release() {
	path := os.join_path(os.vtmp_dir(), 'vox-website-linux-${os.getpid()}')
	defer { os.rm(path) or {} }
	os.write_file(path, '0.1.4\n')!
	mut app := new_app(Config{ version_file: path })!
	app.download_size.version = '0.1.4'
	app.download_size.bytes = {
		deb_name('0.1.4', 'amd64'): i64(17_133_944)
		deb_name('0.1.4', 'arm64'): i64(18_729_050)
	}
	for ua, arch in {
		'Mozilla/5.0 (X11; Linux x86_64)':  'amd64'
		'Mozilla/5.0 (X11; Linux aarch64)': 'arm64'
	} {
		for method in [http.Method.get, .head] {
			ctx := veb.render_request[App, Context](mut app, http.Request{
				url:    '/download/linux'
				method: method
				header: http.new_header(key: .user_agent, value: ua)
			})!
			assert ctx.res.status() == .found
			assert (ctx.res.header.get(.location) or { '' }) == '${releases_url}/download/0.1.4/Vox-0.1.4-${arch}.deb'
			assert (ctx.res.header.get(.cache_control) or { '' }) == 'no-store'
		}
		home := app.download_html(ua)
		assert home.contains('data-download-os="linux"')
		assert home.contains('href="/download/linux?arch=${arch}"')
		assert home.contains('Linux (.deb)<span class="download-button__size">${if arch == 'arm64' {
			'19'
		} else {
			'17'
		}} MB</span>')
		assert !home.contains('<!--linux-')
	}
	for ua in ['Mozilla/5.0 (Macintosh; Intel Mac OS X)', 'Mozilla/5.0 (Linux; Android 13)'] {
		assert app.download_html(ua).contains('data-download-os="macos"')
	}
	for arch in ['amd64', 'arm64', '../../bad'] {
		ctx := veb.render_request[App, Context](mut app, http.Request{ url: '/download/linux?arch=${arch}' })!
		expected := if arch == 'arm64' { 'arm64' } else { 'amd64' }
		assert (ctx.res.header.get(.location) or { '' }) == '${releases_url}/download/0.1.4/Vox-0.1.4-${expected}.deb'
	}
	mut unpublished := new_app(Config{})!
	ctx := veb.render_request[App, Context](mut unpublished, http.Request{ url: '/download/linux' })!
	assert (ctx.res.header.get(.location) or { '' }) == '${releases_url}/latest'
}

fn test_arch_download_serves_the_native_x86_64_package_and_size() {
	path := os.join_path(os.vtmp_dir(), 'vox-website-arch-${os.getpid()}')
	defer { os.rm(path) or {} }
	os.write_file(path, '0.1.5\n')!
	mut app := new_app(Config{ version_file: path })!
	app.download_size.version = '0.1.5'
	app.download_size.bytes = {
		arch_package_name('0.1.5'): i64(18_000_000)
	}
	for method in [http.Method.get, .head] {
		ctx := veb.render_request[App, Context](mut app, http.Request{
			url:    '/download/arch?arch=../../wrong'
			method: method
		})!
		assert ctx.res.status() == .found
		assert (ctx.res.header.get(.location) or { '' }) == '${releases_url}/download/0.1.5/vox-0.1.5-1-x86_64.pkg.tar.zst'
		assert (ctx.res.header.get(.cache_control) or { '' }) == 'no-store'
	}
	home := app.download_html('Mozilla/5.0 (X11; Linux x86_64)')
	assert home.contains('href="/download/arch"')
	assert home.contains('Arch Linux (x86-64)<span class="download-button__size">18 MB</span>')
	assert !home.contains('<!--arch-size-->')
	mut unpublished := new_app(Config{})!
	ctx := veb.render_request[App, Context](mut unpublished, http.Request{ url: '/download/arch' })!
	assert (ctx.res.header.get(.location) or { '' }) == '${releases_url}/latest'
}
