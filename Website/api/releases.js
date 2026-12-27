// Serve only stable Apple Silicon releases that include both expected assets.
module.exports = async function releases(req, res) {
  try {
    const response = await fetch('https://api.github.com/repos/vvvivaldy/sufler-macos/releases?per_page=20', {
      headers: { Accept: 'application/vnd.github+json', 'User-Agent': 'Sufler-release-list' },
      signal: AbortSignal.timeout(4500)
    });
    if (!response.ok) throw Error('Release feed unavailable');
    const data = await response.json();
    const entries = [];
    for (const item of data) {
      if (item.draft || item.prerelease || !/^v\d+\.\d+\.\d+$/.test(item.tag_name)) continue;
      const version = item.tag_name.slice(1);
      const file = 'Sufler-' + version + '.dmg';
      if (![file, file + '.sha256'].every(name => item.assets.some(asset => asset.name === name && asset.state === 'uploaded'))) continue;
      entries.push({version, date:item.published_at.slice(0,10),title:(item.name || item.tag_name).slice(0,110)});
    }
    entries.sort((a,b)=>b.version.localeCompare(a.version,'en',{numeric:true}));
    res.setHeader('Cache-Control', 'public, max-age=60, s-maxage=900, stale-while-revalidate=86400');
    return res.status(200).json(entries);
  } catch {
    res.setHeader('Cache-Control', 'public, max-age=30, s-maxage=60');
    return res.status(200).json([]);
  }
};
