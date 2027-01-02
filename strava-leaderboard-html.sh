# strava-leaderboard-html.sh — sourced by strava-leaderboard.sh.
# Writes $WEB_DIR/index.html and $WEB_DIR/monthly.html.
# Quoted heredoc: nothing shell-expanded; all data flows through activities.json.

# --- 6. Render the static HTML dashboard -----------------------------------
# The page fetches activities.json and does all filtering and leaderboard
# aggregation in the browser, showing one section per club. Single-quoted
# heredoc — nothing below is shell-expanded; all runtime data flows through
# activities.json.
log "rendering HTML..."
cat > "$WEB_DIR/index.html" <<'HTML'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<script>var t=localStorage.getItem('theme');if(t)document.documentElement.dataset.theme=t;</script>
<title>Club Leaderboard</title>
<style>
  :root{--bg:#fafafa;--surface:#fff;--surface-2:#f5f5f5;--text:#222;--text-2:#444;--text-3:#666;--text-4:#888;--border:#eee;--border-2:#ccc;--row-alt:#fafafa;--accent:#fc4c02;--detail-th:#e8e8e8;--hover-row:#fff0eb}
  @media(prefers-color-scheme:dark){:root{--bg:#121212;--surface:#1e1e1e;--surface-2:#252525;--text:#e0e0e0;--text-2:#b0b0b0;--text-3:#909090;--text-4:#6a6a6a;--border:#2a2a2a;--border-2:#3a3a3a;--row-alt:#1a1a1a;--detail-th:#2a2a2a;--hover-row:#2a1200}}
  [data-theme=light]{--bg:#fafafa;--surface:#fff;--surface-2:#f5f5f5;--text:#222;--text-2:#444;--text-3:#666;--text-4:#888;--border:#eee;--border-2:#ccc;--row-alt:#fafafa;--accent:#fc4c02;--detail-th:#e8e8e8;--hover-row:#fff0eb}
  [data-theme=dark]{--bg:#121212;--surface:#1e1e1e;--surface-2:#252525;--text:#e0e0e0;--text-2:#b0b0b0;--text-3:#909090;--text-4:#6a6a6a;--border:#2a2a2a;--border-2:#3a3a3a;--row-alt:#1a1a1a;--detail-th:#2a2a2a;--hover-row:#2a1200}
  body{font-family:system-ui,Arial,sans-serif;margin:2rem auto;max-width:1100px;padding:0 1rem;background:var(--bg);color:var(--text)}
  h1{margin:0 0 .25rem}
  .meta{color:var(--text-3);font-size:.85rem;margin:.75rem 0 1rem}
  .filters{display:flex;flex-wrap:wrap;gap:.5rem;align-items:center;margin:.5rem 0 1rem}
  select{font:inherit;padding:.35rem .5rem;border:1px solid var(--border-2);border-radius:.4rem;background:var(--surface);color:var(--text)}
  table{border-collapse:collapse;width:100%;background:var(--surface);box-shadow:0 1px 3px rgba(0,0,0,.08)}
  th,td{padding:.5rem .75rem;text-align:left;border-bottom:1px solid var(--border)}
  th{background:#fc4c02;color:#fff}
  tr:nth-child(even) td{background:var(--row-alt)}
  td.num{text-align:right;font-variant-numeric:tabular-nums}
  .empty{color:var(--text-3);padding:1rem 0}
  .nav{margin:.25rem 0 1rem;display:flex;flex-wrap:wrap;gap:.4rem}
  .nav a{padding:.4rem .75rem;background:#fc4c02;color:#fff;text-decoration:none;border-radius:.4rem;font-size:.85rem;font-weight:600;flex:0 0 auto;text-align:center}
  .nav a:hover{background:#e34402}
  .club-section{margin-bottom:2rem}
  .club-heading{color:#fc4c02;margin:1.25rem 0 .25rem;font-size:1.1rem;border-bottom:2px solid #fc4c02;padding-bottom:.25rem;display:flex;align-items:center;gap:.5rem}
  .club-heading img{width:1.6rem;height:1.6rem;border-radius:50%;object-fit:cover;flex-shrink:0}
  .club-heading a{font-size:.7em;font-weight:normal;color:#fc4c02;margin-left:auto}
  .club-sub{color:var(--text-3);font-size:.82rem;margin:0 0 .5rem}
  .club-desc{color:var(--text-2);font-size:.82rem;margin:0 0 .75rem;font-style:italic}
  .bar{height:5px;background:#fc4c02;border-radius:3px;margin-top:4px;min-width:3px}
  .person-row{cursor:pointer}
  .person-row:hover td{background:var(--hover-row)}
  .expand-btn{float:right;font-size:.8rem;opacity:.6}
  .ath-cell{display:flex;align-items:center;gap:.4rem}
  .ath-avatar{width:1.4rem;height:1.4rem;border-radius:50%;object-fit:cover;flex-shrink:0;opacity:.9}
  .detail-row td{padding:0;background:var(--surface-2)}
  .detail-table{border-collapse:collapse;width:100%;font-size:.83rem}
  .detail-table th{background:var(--detail-th);color:var(--text-2);font-weight:600;padding:.3rem .6rem}
  .detail-table td{padding:.3rem .6rem;border-bottom:1px solid var(--detail-th)}
  .detail-table td.num{text-align:right}
  .club-alltime{margin:.5rem 0 .75rem}
  .club-alltime-label{font-size:.75rem;font-weight:600;color:var(--text-3);text-transform:uppercase;letter-spacing:.04em;margin-bottom:.35rem}
  .stat-tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(7.5rem,1fr));gap:.4rem;margin:.35rem 0 .75rem}
  .stat-tile{background:var(--surface-2);border:1px solid var(--border);border-radius:.5rem;padding:.5rem .7rem;text-align:center}
  .stat-tile .stv{font-size:1.2rem;font-weight:700;color:#fc4c02}
  .stat-tile .stl{font-size:.72rem;color:var(--text-3);margin-top:.1rem}
  .achieve-section{margin:.25rem 0 .75rem}
  .achieve-section-label{font-size:.75rem;font-weight:600;color:var(--text-3);text-transform:uppercase;letter-spacing:.04em;margin-bottom:.35rem}
  .achieve-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(13rem,1fr));gap:.4rem}
  .achieve-item{background:var(--surface-2);border:1px solid var(--border);border-radius:.5rem;padding:.5rem .75rem;display:flex;align-items:flex-start;gap:.45rem}
  .achieve-icon{font-size:1.2rem;flex-shrink:0;line-height:1.3}
  .achieve-body .abl{font-size:.78rem;color:var(--text-3)}
  .achieve-body .abv{font-weight:600;font-size:.88rem}
  .top5-section{margin:.5rem 0 .75rem}
  .top5-label{font-size:.75rem;font-weight:600;color:var(--text-3);text-transform:uppercase;letter-spacing:.04em;margin-bottom:.35rem}
  .top5-since{font-weight:400;text-transform:none;letter-spacing:0;font-size:.7rem}
  .top5-list{display:flex;flex-direction:column;gap:.3rem}
  .top5-item{display:flex;align-items:center;gap:.6rem;background:var(--surface-2);border:1px solid var(--border);border-radius:.4rem;padding:.4rem .7rem}
  .top5-rank{font-weight:700;font-size:.9rem;color:var(--text-3);min-width:1.4rem;text-align:right;flex-shrink:0}
  .top5-rank.r1{color:#fc4c02}
  .top5-avatar{width:1.8rem;height:1.8rem;border-radius:50%;object-fit:cover;flex-shrink:0}
  .top5-avatar-ph{width:1.8rem;height:1.8rem;border-radius:50%;background:var(--border-2);flex-shrink:0}
  .top5-name{font-size:.9rem;font-weight:500}
  .top5-dist{font-weight:700;color:#fc4c02;font-size:.9rem;font-variant-numeric:tabular-nums}
  .top5-sub{font-size:.75rem;color:var(--text-3)}
  .top5-bar{height:3px;background:#fc4c02;border-radius:2px;margin-top:2px;opacity:.6}
  #theme-tog{margin-left:auto;flex-shrink:0;background:none;border:none;font-size:1.2rem;cursor:pointer;line-height:1;padding:.2rem .4rem;border-radius:.3rem;color:var(--text-3)}
  .sec-handle{display:inline-block;cursor:grab;padding:.1rem .25rem;color:var(--text-3);font-size:.9rem;vertical-align:middle;user-select:none;margin-right:.25rem;opacity:.6;border-radius:.2rem}
  .sec-handle:hover{opacity:1;color:var(--accent)}
  .sec-handle:active{cursor:grabbing}
  .sec.sec-dragging{opacity:.4}
  .sec.sec-drag-over{outline:2px dashed var(--accent);outline-offset:2px}
  .sec-order-reset{font-size:.72rem;color:var(--text-3);background:none;border:1px solid var(--border-2);border-radius:.25rem;padding:.15rem .5rem;cursor:pointer;display:block;margin-left:auto;margin-bottom:.4rem}
  .sec-order-reset:hover{color:var(--accent);border-color:var(--accent)}
@media(pointer:coarse){.sec-handle,.sec-order-reset{display:none}}
#board{overflow-x:auto;-webkit-overflow-scrolling:touch}
</style>
<script src="offline.js"></script>
</head>
<body>
<div style="display:flex;align-items:center;gap:.6rem;margin-bottom:.25rem"><h1 style="margin:0">🏆 Club Leaderboard</h1><button id="theme-tog">🌙</button></div>
<div class="nav"><a href="monthly.html">📅 Club year summary</a> <a href="me/">&#8594; My Activities</a> <a href="me/bike.html">🔧 Bike service</a> <a href="me/stats.html">📊 My Stats</a> <a href="me/heatmap.html">&#128506; Heatmap</a> <a href="me/data-quality.html">&#128203; Data completeness</a> <a href="me/settings.html">&#9881; Settings</a></div>
<div class="filters">
  <label>Year <select id="year"></select></label>
  <label>Month <select id="month"></select></label>
</div>
<div class="meta" id="meta">Loading…</div>
<div id="board"></div>
<div class="meta" id="footer-meta">
  StravaStats for OpenWrt · <span id="footer-source"></span> · <a href="activities.json">activities.json</a><span id="footer-links"></span> · <a href="https://github.com/raczeja/StatsServiceBook" target="_blank" rel="noopener">GitHub</a>
</div>
<script>
"use strict";
var MONTHS = ["January","February","March","April","May","June","July",
              "August","September","October","November","December"];
var yearSel = document.getElementById("year");
var monthSel = document.getElementById("month");
var meta = document.getElementById("meta");
var board = document.getElementById("board");
var footerLinks = document.getElementById("footer-links");
var DATA = null;

function fmtKm(m){ var k=Math.round((m||0)/100)/10; var s=k>=1000?Math.round(k).toString():k.toFixed(1); return s.replace(/\B(?=(\d{3})+(?!\d))/g,' '); }
function fmtNum(n){ return String(Math.floor(n)).replace(/\B(?=(\d{3})+(?!\d))/g,' '); }
function fmtTime(s){ return Math.floor(s/3600)+"h "+Math.floor((s%3600)/60)+"m"; }
function esc(s){ return String(s==null?"":s).replace(/[&<>"]/g,function(c){
  return {"&":"&amp;","<":"&lt;",">":"&gt;","\"":"&quot;"}[c]; }); }
function getLastWeekRange(){
  var n=new Date(), dow=n.getDay(), dsm=dow===0?6:dow-1;
  var mon=new Date(n.getTime()-dsm*86400000); mon.setHours(0,0,0,0);
  var lm=new Date(mon.getTime()-7*86400000), ls=new Date(mon.getTime()-86400000);
  function fmt(d){ return d.getFullYear()+'-'+('0'+(d.getMonth()+1)).slice(-2)+'-'+('0'+d.getDate()).slice(-2); }
  return {from:fmt(lm),to:fmt(ls)};
}
function fallbackToLatestMonth(acts, year, month) {
  var y = year, m = month;
  for (var i = 0; i < 24; i++) {
    var yy = y, mm = m;
    if (acts.some(function(a){ return a.date && +a.date.slice(0,4)===yy && +a.date.slice(5,7)===mm; }))
      return { year: yy, month: mm };
    m--; if (m===0){ m=12; y--; }
    if (y < 2000) break;
  }
  return null;
}

function init(){
  var clubs = DATA.clubs || [];
  var allActs = [];
  clubs.forEach(function(c){ (c.activities||[]).forEach(function(a){ allActs.push(a); }); });

  var now = new Date();
  var curYear = now.getFullYear();
  var curMonth = now.getMonth()+1;

  var yset = {};
  allActs.forEach(function(a){ if(a.date) yset[+a.date.slice(0,4)]=true; });
  yset[curYear] = true;
  var years = Object.keys(yset).map(Number).sort(function(a,b){ return b-a; });

  yearSel.innerHTML = years.map(function(y){
    return '<option value="'+y+'">'+y+'</option>';
  }).join("");
  yearSel.value = years.indexOf(curYear)>=0 ? curYear : years[0];

  var opts = ['<option value="all">Whole year</option>'];
  for(var i=0;i<12;i++) opts.push('<option value="'+(i+1)+'">'+MONTHS[i]+'</option>');
  monthSel.innerHTML = opts.join("");
  monthSel.value = String(curMonth);

  var _fb = fallbackToLatestMonth(allActs, +yearSel.value, +monthSel.value);
  if(_fb){ yearSel.value=String(_fb.year); monthSel.value=String(_fb.month); }

  var lks = "";
  clubs.forEach(function(c){
    var label = (c.club && c.club.name) ? esc(c.club.name) : ('club '+esc(c.clubId));
    lks += ' · <a href="leaderboard_'+esc(c.clubId)+'.json">'+label+' all-time JSON</a>';
  });
  footerLinks.innerHTML = lks;
  var fsrc = document.getElementById("footer-source");
  if(fsrc) fsrc.textContent = DATA.source === "scrape"
    ? "scrape mode · real activity dates"
    : "scrape mode";

  yearSel.onchange = render;
  monthSel.onchange = render;
  render();
}

function toggleDetail(id){
  var el = document.getElementById(id);
  if(el) el.style.display = el.style.display==='none' ? '' : 'none';
}

function hasLetter(s){return !!(s&&s.replace(/[\s.,\-]/g,'').length>0);}
function pickLastname(ln1,ln2){
  if(hasLetter(ln1)) return ln1;
  if(hasLetter(ln2)) return ln2;
  return ln1;
}
function buildAthReg(allActs){
  var n2p={};
  (allActs||[]).forEach(function(a){
    var pm=a.profile_medium||'', fn=a.firstname||'', ln=a.lastname||'';
    if(!pm||!fn) return;
    if(hasLetter(ln)&&!n2p[fn+'|'+ln]) n2p[fn+'|'+ln]=pm;
    if(!n2p[fn+'|']) n2p[fn+'|']=pm;
  });
  return n2p;
}
function athKey(a,n2p){
  if(a.athlete_id) return 'id:'+a.athlete_id;
  var pm=a.profile_medium||'';
  if(pm) return pm;
  var fn=a.firstname||'', ln=a.lastname||'';
  if(n2p){
    var rp=n2p[hasLetter(ln)?fn+'|'+ln:fn+'|'];
    if(rp) return rp;
  }
  return fn+'|'+ln;
}

function renderClubTable(acts, tablePrefix, allActs, lastWeek, n2p){
  var map = {};
  acts.forEach(function(a){
    var k = athKey(a,n2p);
    var e = map[k];
    if(!e){ e=map[k]={_key:k,firstname:a.firstname,lastname:a.lastname,distance:0,moving_time:0,elev:0,count:0,items:[]}; }
    else { e.lastname=pickLastname(e.lastname,a.lastname); }
    e.distance+=a.distance||0;
    e.moving_time+=a.moving_time||0;
    e.elev+=a.total_elevation_gain||0;
    e.count++;
    e.items.push(a);
  });
  var lwMap = {};
  (allActs||[]).forEach(function(a){
    if(a.date && lastWeek && a.date>=lastWeek.from && a.date<=lastWeek.to){
      var k=athKey(a,n2p);
      lwMap[k]=(lwMap[k]||0)+(a.distance||0);
    }
  });
  var members = Object.keys(map).map(function(k){ return map[k]; })
    .sort(function(x,y){ return y.distance-x.distance; });
  if(members.length===0) return '<p class="empty">No activities for this period.</p>';
  var maxDist = members[0].distance || 1;
  var html = '<table><thead><tr><th>#</th><th>Athlete</th><th>Distance</th>'+
    '<th>Time</th><th>Elev (m)</th><th>Activities</th><th>Avg km/h</th>'+(lastWeek?'<th>Last week</th>':'')+
    '</tr></thead><tbody>';
  members.forEach(function(m,i){
    var avg = m.moving_time>0 ? (m.distance/m.moving_time*3.6) : 0;
    var pct = maxDist>0 ? Math.max(3, Math.round(m.distance/maxDist*100)) : 3;
    var did = tablePrefix+'-d'+i;
    var lw = lwMap[m._key]||0;
    html += '<tr class="person-row" onclick="toggleDetail(\''+did+'\')" title="Click to show activities">'+
      '<td class="num">'+(i+1)+'</td>'+
      '<td><div class="ath-cell">'+(m.pm?'<img class="ath-avatar" src="'+esc(m.pm)+'" alt="" loading="lazy">':'')+esc(m.firstname)+' '+esc(m.lastname)+'<span class="expand-btn">▾</span></div></td>'+
      '<td class="num">'+fmtKm(m.distance)+' km<div class="bar" style="width:'+pct+'%"></div></td>'+
      '<td class="num">'+fmtTime(m.moving_time)+'</td>'+
      '<td class="num">'+fmtNum(m.elev)+'</td>'+
      '<td class="num">'+m.count+'</td>'+
      '<td class="num">'+avg.toFixed(1)+'</td>'+
      (lastWeek?'<td class="num">'+fmtKm(lw)+' km</td>':'')+
      '</tr>';
    html += '<tr id="'+did+'" class="detail-row" style="display:none"><td colspan="'+(lastWeek?8:7)+'">';
    html += '<table class="detail-table"><thead><tr>'+
      '<th>Date</th><th>Sport</th><th>Distance</th><th>Time</th><th>Elev (m)</th><th>Avg km/h</th><th>Strava</th>'+
      '</tr></thead><tbody>';
    m.items.slice().sort(function(a,b){ return (b.date||'').localeCompare(a.date||''); })
      .forEach(function(a){
        var aspd = (a.moving_time||0)>0 ? ((a.distance||0)/(a.moving_time)*3.6).toFixed(1) : '–';
        var sid = (a.signature && /^\d+$/.test(a.signature))
          ? '<a href="https://www.strava.com/activities/'+esc(a.signature)+'" target="_blank" rel="noopener">'+esc(a.signature)+'</a>'
          : '';
        html += '<tr>'+
          '<td>'+esc(a.date||'')+'</td>'+
          '<td>'+esc(a.sport_type||'')+'</td>'+
          '<td class="num">'+fmtKm(a.distance||0)+' km</td>'+
          '<td class="num">'+fmtTime(a.moving_time||0)+'</td>'+
          '<td class="num">'+fmtNum(a.total_elevation_gain||0)+'</td>'+
          '<td class="num">'+aspd+'</td>'+
          '<td>'+sid+'</td></tr>';
      });
    html += '</tbody></table></td></tr>';
  });
  html += '</tbody></table>';
  return html;
}

function renderThisYearTiles(allActs,n2p){
  var curYear=new Date().getFullYear();
  var allTimeFirst=allActs.reduce(function(mn,a){ return a.date&&(!mn||a.date<mn)?a.date:mn; },'');
  var clubStartedThisYear=allTimeFirst && allTimeFirst.slice(0,4)===String(curYear);
  var acts=allActs.filter(function(a){ return a.date && +a.date.slice(0,4)===curYear; });
  if(acts.length===0) return '';
  var dist=0,time=0,elev=0,ath={},firstDate='';
  acts.forEach(function(a){
    dist+=a.distance||0; time+=a.moving_time||0; elev+=a.total_elevation_gain||0;
    ath[athKey(a,n2p)]=true;
    if(a.date && (!firstDate || a.date<firstDate)) firstDate=a.date;
  });
  var avg=time>0?(dist/time*3.6):0;
  var sinceStr=(clubStartedThisYear && firstDate)
    ? ' <span class="top5-since">since '+esc(firstDate)+'</span>' : '';
  return '<div class="club-alltime">'+
    '<div class="club-alltime-label">This year ('+curYear+')'+sinceStr+'</div>'+
    '<div class="stat-tiles">'+
    '<div class="stat-tile"><div class="stv">'+fmtKm(dist)+'</div><div class="stl">km</div></div>'+
    '<div class="stat-tile"><div class="stv">'+acts.length+'</div><div class="stl">activities</div></div>'+
    '<div class="stat-tile"><div class="stv">'+fmtNum(elev)+'</div><div class="stl">m elevation</div></div>'+
    '<div class="stat-tile"><div class="stv">'+Object.keys(ath).length+'</div><div class="stl">athletes</div></div>'+
    '<div class="stat-tile"><div class="stv">'+avg.toFixed(1)+'</div><div class="stl">avg km/h</div></div>'+
    '</div></div>';
}

function renderClubAlltimeTiles(allActs,n2p){
  if(!allActs || allActs.length===0) return '';
  var dist=0,time=0,elev=0,ath={},firstDate=null;
  allActs.forEach(function(a){
    dist+=a.distance||0; time+=a.moving_time||0; elev+=a.total_elevation_gain||0;
    ath[athKey(a,n2p)]=true;
    if(a.date && (!firstDate || a.date<firstDate)) firstDate=a.date;
  });
  var sinceAlltime=firstDate?' <span class="top5-since">since '+esc(firstDate)+'</span>':'';
  return '<div class="club-alltime">'+
    '<div class="club-alltime-label">Club all-time'+sinceAlltime+'</div>'+
    '<div class="stat-tiles">'+
    '<div class="stat-tile"><div class="stv">'+fmtKm(dist)+'</div><div class="stl">km total</div></div>'+
    '<div class="stat-tile"><div class="stv">'+allActs.length+'</div><div class="stl">activities</div></div>'+
    '<div class="stat-tile"><div class="stv">'+fmtNum(elev)+'</div><div class="stl">m elevation</div></div>'+
    '<div class="stat-tile"><div class="stv">'+Object.keys(ath).length+'</div><div class="stl">athletes</div></div>'+
    '</div></div>';
}

function renderTop5Year(allActs,year,n2p){
  var acts=allActs.filter(function(a){ return a.date && +a.date.slice(0,4)===year; });
  if(acts.length===0) return '';
  // Earliest date across all history (not just this year)
  var allTimeFirst=allActs.reduce(function(mn,a){ return a.date&&(!mn||a.date<mn)?a.date:mn; },'');
  var clubStartedThisYear=allTimeFirst && allTimeFirst.slice(0,4)===String(year);
  var map={},firstDate='';
  acts.forEach(function(a){
    var k=athKey(a,n2p);
    if(!map[k]) map[k]={fn:a.firstname,ln:a.lastname,dist:0,cnt:0,pm:a.profile_medium||''};
    else { map[k].ln=pickLastname(map[k].ln,a.lastname); }
    map[k].dist+=a.distance||0; map[k].cnt++;
    if(a.profile_medium && !map[k].pm) map[k].pm=a.profile_medium;
    if(a.date && (!firstDate || a.date<firstDate)) firstDate=a.date;
  });
  var top=Object.keys(map).map(function(k){return map[k];})
    .sort(function(a,b){return b.dist-a.dist;}).slice(0,5);
  if(top.length===0) return '';
  var maxDist=top[0].dist||1;
  var sinceStr=(clubStartedThisYear && firstDate)
    ? ' <span class="top5-since">since '+esc(firstDate)+'</span>' : '';
  var h='<div class="top5-section"><div class="top5-label">Top 5 &middot; '+year+sinceStr+'</div><div class="top5-list">';
  top.forEach(function(m,i){
    var rank=i+1;
    var av=m.pm
      ? '<img class="top5-avatar" src="'+esc(m.pm)+'" alt="">'
      : '<div class="top5-avatar-ph"></div>';
    var pct=Math.max(5,Math.round(m.dist/maxDist*100));
    h+='<div class="top5-item">'+
      '<span class="top5-rank'+(rank===1?' r1':'')+'">#'+rank+'</span>'+
      av+
      '<div style="flex:1;min-width:0"><div class="top5-name">'+esc(m.fn)+' '+esc(m.ln)+'</div>'+
      '<div class="top5-bar" style="width:'+pct+'%"></div></div>'+
      '<div style="text-align:right;flex-shrink:0"><div class="top5-dist">'+fmtKm(m.dist)+' km</div>'+
      '<div class="top5-sub">'+m.cnt+' activities</div></div>'+
      '</div>';
  });
  h+='</div></div>';
  return h;
}

function renderPeriodTiles(acts,label,n2p){
  if(acts.length===0) return '';
  var dist=0,time=0,elev=0,ath={};
  acts.forEach(function(a){
    dist+=a.distance||0; time+=a.moving_time||0; elev+=a.total_elevation_gain||0;
    ath[athKey(a,n2p)]=true;
  });
  var avg=time>0?(dist/time*3.6):0;
  return '<div class="club-alltime"><div class="club-alltime-label">'+esc(label)+'</div><div class="stat-tiles">'+
    '<div class="stat-tile"><div class="stv">'+fmtKm(dist)+'</div><div class="stl">km</div></div>'+
    '<div class="stat-tile"><div class="stv">'+acts.length+'</div><div class="stl">activities</div></div>'+
    '<div class="stat-tile"><div class="stv">'+fmtNum(elev)+'</div><div class="stl">m elevation</div></div>'+
    '<div class="stat-tile"><div class="stv">'+Object.keys(ath).length+'</div><div class="stl">athletes</div></div>'+
    '<div class="stat-tile"><div class="stv">'+avg.toFixed(1)+'</div><div class="stl">avg km/h</div></div>'+
    '</div></div>';
}

function renderAchievements(acts,label,n2p){
  if(acts.length<1) return '';
  var fastest=null,fastSpd=0,longest=null,longestD=0,topElev=null,topElevD=0;
  var athCount={},athElev={},athDname={};
  acts.forEach(function(a){
    if((a.moving_time||0)>0&&(a.distance||0)>1000){
      var spd=a.distance/a.moving_time*3.6;
      if(spd>fastSpd){fastSpd=spd;fastest=a;}
    }
    if((a.distance||0)>longestD){longestD=a.distance;longest=a;}
    if((a.total_elevation_gain||0)>topElevD){topElevD=a.total_elevation_gain;topElev=a;}
    var key=athKey(a,n2p);
    athCount[key]=(athCount[key]||0)+1;
    athElev[key]=(athElev[key]||0)+(a.total_elevation_gain||0);
    if(!athDname[key]){athDname[key]={fn:a.firstname||'',ln:a.lastname||''};}
    else{athDname[key].ln=pickLastname(athDname[key].ln,a.lastname||'');}
  });
  var mostActiveKey=null,mostActiveN=0;
  Object.keys(athCount).forEach(function(k){if(athCount[k]>mostActiveN){mostActiveN=athCount[k];mostActiveKey=k;}});
  var topClimberKey=null,topClimberM=0;
  Object.keys(athElev).forEach(function(k){if(athElev[k]>topClimberM){topClimberM=athElev[k];topClimberKey=k;}});
  if(!fastest&&!longest&&!topElev&&!mostActiveKey) return '';
  function ai(icon,lbl,val,sub){
    return '<div class="achieve-item"><div class="achieve-icon">'+icon+'</div>'+
      '<div class="achieve-body"><div class="abl">'+esc(lbl)+'</div>'+
      '<div class="abv">'+val+'</div>'+(sub?'<div class="abl">'+esc(sub)+'</div>':'')+
      '</div></div>';
  }
  function keyName(k){var d=athDname[k]||{fn:'',ln:''};return esc(d.fn)+' '+esc(d.ln);}
  var h='<div class="achieve-section"><div class="achieve-section-label">Highlights &middot; '+esc(label)+'</div><div class="achieve-grid">';
  if(mostActiveKey) h+=ai('&#128293;','Most active',keyName(mostActiveKey)+' &mdash; '+mostActiveN+' '+(mostActiveN===1?'activity':'activities'),'');
  if(topClimberKey&&topClimberM>0) h+=ai('&#128304;','Top climber',keyName(topClimberKey)+' &mdash; '+fmtNum(topClimberM)+' m total','');
  if(fastest) h+=ai('&#9889;','Fastest single',esc(fastest.firstname)+' '+esc(fastest.lastname)+' &mdash; '+fastSpd.toFixed(1)+' km/h',fastest.sport_type||'');
  if(longest) h+=ai('&#128207;','Longest single',esc(longest.firstname)+' '+esc(longest.lastname)+' &mdash; '+fmtKm(longestD)+' km',longest.sport_type||'');
  if(topElev) h+=ai('&#127956;','Best elevation single',esc(topElev.firstname)+' '+esc(topElev.lastname)+' &mdash; '+fmtNum(topElevD)+' m',topElev.sport_type||'');
  h+='</div></div>';
  return h;
}

function render(){
  var year = +yearSel.value;
  var month = monthSel.value;
  var label = month==="all" ? String(year) : MONTHS[+month-1]+" "+year;
  var clubs = DATA.clubs || [];
  var sport = DATA.sport || "all";
  var _now = new Date(), _cy = _now.getFullYear(), _cm = _now.getMonth()+1;
  var isCurrentPeriod = (year === _cy) && (month === "all" || +month === _cm);
  var lastWeek = isCurrentPeriod ? getLastWeekRange() : null;

  var totalDist = 0, totalActs = 0;
  var html = "";

  clubs.forEach(function(club, i){
    var clubAllActs = club.activities||[];
    var n2p = buildAthReg(clubAllActs);
    var acts = clubAllActs.filter(function(a){
      if(!a.date) return false;
      if(+a.date.slice(0,4)!==year) return false;
      if(month!=="all" && +a.date.slice(5,7)!==+month) return false;
      return true;
    });
    acts.forEach(function(a){ totalDist+=a.distance||0; totalActs++; });
    var info = club.club || {};
    var title = info.name ? esc(info.name) : ('Club '+esc(club.clubId));
    html += '<section class="club-section">';
    html += '<h2 class="club-heading">';
    if(info.profile_medium)
      html += '<img src="'+esc(info.profile_medium)+'" alt="">';
    html += title;
    if(info.url)
      html += '<a href="https://www.strava.com/clubs/'+esc(info.url)+'" target="_blank" rel="noopener">strava.com/clubs/'+esc(info.url)+'</a>';
    html += '</h2>';
    var sub = [];
    if(info.city || info.country) sub.push([info.city,info.country].filter(Boolean).map(esc).join(', '));
    if(info.member_count) sub.push(info.member_count+' members');
    if(info.sport_type) sub.push(esc(info.sport_type));
    if(sub.length) html += '<p class="club-sub">'+sub.join(' · ')+'</p>';
    if(info.description) html += '<p class="club-desc">'+esc(info.description)+'</p>';
    var _tbl=renderClubTable(acts, esc(club.clubId||String(i)), clubAllActs, lastWeek, n2p);
    var _top5=renderTop5Year(clubAllActs,year,n2p);
    var _period=renderPeriodTiles(acts,label,n2p);
    var _achieve=renderAchievements(acts,label,n2p);
    var _thisyr=renderThisYearTiles(clubAllActs,n2p);
    var _alltime=renderClubAlltimeTiles(clubAllActs,n2p);
    html += '<div class="sec" data-sid="table">'+_tbl+'</div>';
    if(_top5) html += '<div class="sec" data-sid="top5">'+_top5+'</div>';
    if(_period) html += '<div class="sec" data-sid="period">'+_period+'</div>';
    if(_achieve) html += '<div class="sec" data-sid="achievements">'+_achieve+'</div>';
    if(_thisyr) html += '<div class="sec" data-sid="thisyear">'+_thisyr+'</div>';
    if(_alltime) html += '<div class="sec" data-sid="alltime">'+_alltime+'</div>';
    html += '</section>';
  });

  meta.innerHTML = "Sport: "+esc(sport)+" · "+clubs.length+" club(s) · "+
    totalActs+" activities · "+fmtKm(totalDist)+" km total · "+esc(label)+
    "";
  board.innerHTML = html;
  if(typeof window._lbSecAfterRender==='function')window._lbSecAfterRender();
}

fetch("activities.json",{cache:"no-cache"})
  .then(function(r){ if(!r.ok) throw new Error("HTTP "+r.status); return r.json(); })
  .then(function(d){ DATA=d; init(); })
  .catch(function(err){
    meta.textContent="Failed to load activities.json ("+err.message+
      "). Open this page via the router's web server, not from a file.";
  });

// Called by offline.js when a sync rewrote activities.json: reload the data, rebuild
// the selectors and put the user's year/month back.
window.onDataChanged=function(){
  return fetch("activities.json",{cache:"no-store"})
    .then(function(r){ if(!r.ok) throw new Error("HTTP "+r.status); return r.json(); })
    .then(function(d){
      var y=yearSel.value, m=monthSel.value;
      DATA=d; init();
      if([].some.call(yearSel.options,function(o){return o.value===y;})) yearSel.value=y;
      monthSel.value=m;
      render();
    });
};

(function(){
  var root=document.documentElement;
  var btn=document.getElementById('theme-tog');
  var saved=localStorage.getItem('theme');
  if(saved) root.dataset.theme=saved;
  function isDark(){return root.dataset.theme==='dark'||(!root.dataset.theme&&matchMedia('(prefers-color-scheme:dark)').matches);}
  function syncBtn(){btn.textContent=isDark()?'☀️':'🌙';}
  syncBtn();
  btn.onclick=function(){root.dataset.theme=isDark()?'light':'dark';localStorage.setItem('theme',root.dataset.theme);syncBtn();};
  matchMedia('(prefers-color-scheme:dark)').addEventListener('change',syncBtn);
})();
(function(){
  var LB_SEC_KEY='ssb-lb-sec';
  var LB_SEC_DEFAULT=['table','period','achievements','top5','thisyear','alltime'];
  var board=document.getElementById('board');
  if(!board)return;
  var dragSrc=null;
  function getSecs(wrap){return Array.prototype.filter.call(wrap.children,function(el){return el.classList&&el.classList.contains('sec');});}
  function saveOrder(wrap){try{localStorage.setItem(LB_SEC_KEY,JSON.stringify(getSecs(wrap).map(function(s){return s.getAttribute('data-sid');})));}catch(e){}}
  function getOrder(allSids){
    var saved=null;try{saved=JSON.parse(localStorage.getItem(LB_SEC_KEY));}catch(e){}
    var order=[];
    if(saved){saved.forEach(function(sid){if(allSids.indexOf(sid)>=0)order.push(sid);});allSids.forEach(function(sid){if(order.indexOf(sid)<0)order.push(sid);});}
    else{LB_SEC_DEFAULT.forEach(function(sid){if(allSids.indexOf(sid)>=0)order.push(sid);});allSids.forEach(function(sid){if(order.indexOf(sid)<0)order.push(sid);});}
    return order;
  }
  function doReset(){
    try{localStorage.removeItem(LB_SEC_KEY);}catch(e){}
    var clubSecs=board.querySelectorAll('.club-section');
    for(var i=0;i<clubSecs.length;i++){
      var wrap=clubSecs[i];
      var allSids=getSecs(wrap).map(function(s){return s.getAttribute('data-sid');});
      var secMap={};getSecs(wrap).forEach(function(s){secMap[s.getAttribute('data-sid')]=s;});
      LB_SEC_DEFAULT.forEach(function(sid){if(secMap[sid])wrap.appendChild(secMap[sid]);});
      allSids.forEach(function(sid){if(secMap[sid]&&LB_SEC_DEFAULT.indexOf(sid)<0)wrap.appendChild(secMap[sid]);});
    }
  }
  function applyOrderAndInject(wrap){
    var allSids=getSecs(wrap).map(function(s){return s.getAttribute('data-sid');});
    var order=getOrder(allSids);
    var secMap={};getSecs(wrap).forEach(function(s){secMap[s.getAttribute('data-sid')]=s;});
    order.forEach(function(sid){if(secMap[sid])wrap.appendChild(secMap[sid]);});
    getSecs(wrap).forEach(function(s){
      var old=s.querySelector('.sec-handle');if(old)old.parentNode.removeChild(old);
      var sid=s.getAttribute('data-sid');
      var handle=document.createElement('span');handle.className='sec-handle';handle.title='Drag to reorder';handle.textContent='⠿';
      handle.setAttribute('draggable','true');
      handle.addEventListener('dragstart',function(e){dragSrc={wrap:wrap,sid:sid};s.classList.add('sec-dragging');if(e.dataTransfer){e.dataTransfer.effectAllowed='move';try{e.dataTransfer.setDragImage(s,0,0);}catch(_){}}e.stopPropagation();});
      handle.addEventListener('dragend',function(){s.classList.remove('sec-dragging');dragSrc=null;getSecs(wrap).forEach(function(x){x.classList.remove('sec-drag-over');});});
      s.ondragover=function(e){if(dragSrc&&dragSrc.wrap===wrap&&dragSrc.sid!==sid){e.preventDefault();s.classList.add('sec-drag-over');}};
      s.ondragleave=function(e){if(!s.contains(e.relatedTarget))s.classList.remove('sec-drag-over');};
      s.ondrop=function(e){
        e.preventDefault();
        if(!dragSrc||dragSrc.wrap!==wrap||dragSrc.sid===sid)return;
        var secs=getSecs(wrap);var srcEl=null,tgtEl=null;
        for(var i=0;i<secs.length;i++){if(secs[i].getAttribute('data-sid')===dragSrc.sid)srcEl=secs[i];if(secs[i].getAttribute('data-sid')===sid)tgtEl=secs[i];}
        if(!srcEl||!tgtEl)return;
        var rect=tgtEl.getBoundingClientRect();
        if((e.clientY||0)<rect.top+rect.height/2)wrap.insertBefore(srcEl,tgtEl);else wrap.insertBefore(srcEl,tgtEl.nextSibling);
        getSecs(wrap).forEach(function(x){x.classList.remove('sec-drag-over');});
        saveOrder(wrap);
      };
      s.insertBefore(handle,s.firstChild);
    });
  }
  function ensureResetBtn(){
    if(board.previousElementSibling&&board.previousElementSibling.classList.contains('sec-order-reset'))return;
    var rb=document.createElement('button');rb.className='sec-order-reset';rb.textContent='↺ Reset section order';
    rb.onclick=function(){doReset();injectAll();};
    board.parentNode.insertBefore(rb,board);
  }
  function injectAll(){
    ensureResetBtn();
    var clubSecs=board.querySelectorAll('.club-section');
    for(var i=0;i<clubSecs.length;i++)applyOrderAndInject(clubSecs[i]);
  }
  window._lbSecAfterRender=injectAll;
})();
</script>
</body>
</html>
HTML

log "wrote $WEB_DIR/index.html"

# --- 7. Render monthly top-three page --------------------------------------
cat > "$WEB_DIR/monthly.html" <<'HTML'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<script>var t=localStorage.getItem('theme');if(t)document.documentElement.dataset.theme=t;</script>
<title>Club Year Summary</title>
<style>
  :root{--bg:#fafafa;--surface:#fff;--surface-2:#f5f5f5;--text:#222;--text-2:#444;--text-3:#666;--border:#eee;--border-2:#ccc;--row-alt:#fafafa;--accent:#fc4c02}
  @media(prefers-color-scheme:dark){:root{--bg:#121212;--surface:#1e1e1e;--surface-2:#252525;--text:#e0e0e0;--text-2:#b0b0b0;--text-3:#909090;--border:#2a2a2a;--border-2:#3a3a3a;--row-alt:#1a1a1a}}
  [data-theme=light]{--bg:#fafafa;--surface:#fff;--surface-2:#f5f5f5;--text:#222;--text-2:#444;--text-3:#666;--border:#eee;--border-2:#ccc;--row-alt:#fafafa}
  [data-theme=dark]{--bg:#121212;--surface:#1e1e1e;--surface-2:#252525;--text:#e0e0e0;--text-2:#b0b0b0;--text-3:#909090;--border:#2a2a2a;--border-2:#3a3a3a;--row-alt:#1a1a1a}
  body{font-family:system-ui,Arial,sans-serif;margin:2rem auto;max-width:900px;padding:0 1rem;background:var(--bg);color:var(--text)}
  h1{margin:0 0 .25rem}
  h2{color:var(--accent);margin:1.5rem 0 .5rem}
  h3{margin:.75rem 0 .6rem;font-size:1rem}
  .meta{color:var(--text-3);font-size:.85rem;margin:.75rem 0 1rem}
  .nav{margin:.75rem 0 1rem;display:flex;flex-wrap:wrap;gap:.4rem}
  .nav a{padding:.4rem .75rem;background:var(--accent);color:#fff;text-decoration:none;border-radius:.4rem;font-size:.85rem;font-weight:600}
  .table-wrap{overflow-x:auto;border:1px solid var(--border-2);border-radius:1rem;background:var(--surface)}
  table{border-collapse:separate;border-spacing:0;width:100%;min-width:max-content}
  th,td{padding:.55rem .8rem;text-align:left;border-right:1px solid var(--border-2);border-bottom:1px solid var(--border-2);vertical-align:top}
  th{font-weight:650;font-size:1rem;color:var(--text);background:var(--surface)}
  thead th:not(:first-child),tbody td:not(:first-child){min-width:220px}
  th:first-child,td:first-child{width:150px;min-width:130px;font-weight:650;position:sticky;left:0;background:var(--surface);z-index:1}
  th:last-child,td:last-child{border-right:0}
  tbody tr:last-child td{border-bottom:0}
  .club-head{display:flex;align-items:center;gap:.45rem}
  .club-head small{display:block;color:var(--text-3);font-size:.75rem;font-weight:400}
  .rank-list{display:grid;gap:.2rem}
  .rank-entry{white-space:nowrap}
  .rank{display:inline-block;min-width:1.35rem;color:var(--text)}
  .podium-section{margin:1rem 0 1.5rem}
  .podium-section h2{margin:.5rem 0 .25rem}
  .podium-note{color:var(--text-3);font-size:.82rem;margin:0 0 .65rem}
  .podium-legend{display:flex;flex-wrap:wrap;gap:.75rem;margin:.5rem 0 .75rem;font-size:.75rem;color:var(--text-3)}
  .podium-legend span{display:inline-flex;align-items:center;gap:.3rem}
  .podium-key{width:.65rem;height:.65rem;border-radius:2px;display:inline-block}
  .podium-first{background:#d6a500}
  .podium-second{background:#9aa8b5}
  .podium-third{background:#b9784a}
  .podium-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,20rem),1fr));gap:.65rem}
  .podium-card{background:var(--surface);border:1px solid var(--border-2);border-radius:.7rem;padding:.7rem .8rem}
  .podium-club{font-size:.95rem;font-weight:700;margin:0 0 .55rem}
  .podium-coverage{color:var(--text-3);font-size:.75rem;margin:-.35rem 0 .55rem}
  .podium-person{padding:.45rem 0;border-top:1px solid var(--border)}
  .podium-person-head{display:flex;align-items:center;gap:.5rem}
  .podium-rank{color:var(--text-3);font-weight:700;min-width:1.25rem}
  .podium-name{font-weight:600;overflow-wrap:anywhere}
  .podium-points{margin-left:auto;color:var(--accent);white-space:nowrap;font-variant-numeric:tabular-nums}
  .podium-place-counts{display:flex;gap:.6rem;margin:.15rem 0 .3rem 1.75rem;color:var(--text-3);font-size:.72rem}
  .podium-bar{display:flex;height:.55rem;overflow:hidden;border-radius:1rem;margin-left:1.75rem;background:var(--surface-2)}
  .podium-bar span{height:100%;min-width:0}
  .empty{color:var(--text-3)}
  .yr-note{color:var(--text-3);font-size:.82rem;margin:0 0 .65rem}
  .yr-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,20rem),1fr));gap:.65rem}
  .yr-card{background:var(--surface);border:1px solid var(--border-2);border-radius:.7rem;padding:.7rem .8rem}
  .yr-club{font-size:.95rem;font-weight:700;margin:0 0 .55rem}
  .yr-head{display:flex;align-items:center;gap:.6rem;flex-wrap:wrap;margin:.5rem 0 .25rem}
  .yr-head h2{margin:0}
  .page-year{display:flex;align-items:center;gap:.55rem;margin:.65rem 0 1rem;font-size:.9rem;font-weight:600}
  .page-year select,.yr-head select{font:inherit;padding:.25rem .5rem;border:1px solid var(--border-2);border-radius:.4rem;background:var(--surface);color:var(--text)}
  .top5-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,20rem),1fr));gap:.65rem}
  .top5-card{background:var(--surface);border:1px solid var(--border-2);border-radius:.7rem;padding:.7rem .8rem}
  .top5-card h3{margin:0 0 .55rem}
  .top5-section{margin:.5rem 0 .75rem}
  .top5-label{font-size:.75rem;font-weight:600;color:var(--text-3);text-transform:uppercase;letter-spacing:.04em;margin-bottom:.35rem}
  .top5-since{font-weight:400;text-transform:none;letter-spacing:0;font-size:.7rem}
  .top5-list{display:flex;flex-direction:column;gap:.3rem}
  .top5-item{display:flex;align-items:center;gap:.6rem;background:var(--surface-2);border:1px solid var(--border);border-radius:.4rem;padding:.4rem .7rem}
  .top5-rank{font-weight:700;font-size:.9rem;color:var(--text-3);min-width:1.4rem;text-align:right;flex-shrink:0}
  .top5-rank.r1{color:#fc4c02}
  .top5-avatar{width:1.8rem;height:1.8rem;border-radius:50%;object-fit:cover;flex-shrink:0}
  .top5-avatar-ph{width:1.8rem;height:1.8rem;border-radius:50%;background:var(--border-2);flex-shrink:0}
  .top5-name{font-size:.9rem;font-weight:500}
  .top5-dist{font-weight:700;color:#fc4c02;font-size:.9rem;font-variant-numeric:tabular-nums}
  .top5-sub{font-size:.75rem;color:var(--text-3)}
  .top5-bar{height:3px;background:#fc4c02;border-radius:2px;margin-top:2px;opacity:.6}
  .yr-tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(9rem,1fr));gap:.5rem;margin:.2rem 0 .8rem}
  .yr-tile{background:var(--surface-2);border-radius:.5rem;padding:.5rem .6rem}
  .yr-tile b{display:block;font-size:1.15rem;font-variant-numeric:tabular-nums}
  .yr-tile span{color:var(--text-3);font-size:.75rem}
  .yr-sub{font-size:.8rem;font-weight:700;color:var(--text-2);margin:.8rem 0 .3rem}
  .yr-list{margin:0;padding:0;list-style:none;font-size:.85rem;display:grid;gap:.2rem}
  .yr-list li span{color:var(--text-3);font-size:.75rem}
  .yr-more{font-size:.85rem;margin-top:.2rem}
  .yr-more summary{cursor:pointer;color:var(--text-3);font-size:.75rem}
  .yr-more[open] summary{margin-bottom:.2rem}
  .yr-chart{width:100%;height:auto;display:block}
  .yr-chart text{fill:var(--text-3);font-size:8px;text-anchor:middle}
  .yr-chart .yr-best-lbl{fill:var(--accent);font-weight:700}
  .yr-bar{fill:var(--accent);opacity:.4}
  .yr-bar.best{opacity:1}
  @media(max-width:600px){body{margin:1rem auto;padding:0 .6rem}th,td{padding:.45rem .55rem}thead th:not(:first-child),tbody td:not(:first-child){min-width:190px}th:first-child,td:first-child{width:100px;min-width:90px}}
  .error{color:#c62828}
</style>
<script src="offline.js"></script>
</head>
<body>
<h1>📅 Club Year Summary</h1>
<div class="page-year"><label for="year-select">Year</label><select id="year-select" aria-label="Year"></select></div>
<div class="nav"><a href="index.html">🏆 Club leaderboard</a> <a href="me/settings.html">&#9881; Settings</a></div>
<div class="meta" id="meta">Loading…</div>
<section id="podium-summary" aria-labelledby="podium-heading"></section>
<section id="top5-km" aria-labelledby="top5-heading"></section>
<section id="year-review" aria-labelledby="yr-heading"></section>
<main id="board"></main>
<script>
"use strict";
var MONTHS=["January","February","March","April","May","June","July","August","September","October","November","December"];
var meta=document.getElementById("meta");
var board=document.getElementById("board");
var podiumSummary=document.getElementById("podium-summary");
var yearReview=document.getElementById("year-review");
var DATA=null;

function esc(s){return String(s==null?"":s).replace(/[&<>"]/g,function(c){
  return {"&":"&amp;","<":"&lt;",">":"&gt;","\"":"&quot;"}[c];});}
function hasLetter(s){return !!(s&&s.replace(/[\s.,\-]/g,"").length>0);}
function pickLastname(a,b){return hasLetter(a)?a:(hasLetter(b)?b:a);}
function buildAthReg(acts){
  var n2p={};
  acts.forEach(function(a){
    var pm=a.profile_medium||"",fn=a.firstname||"",ln=a.lastname||"";
    if(!pm||!fn)return;
    if(hasLetter(ln)&&!n2p[fn+"|"+ln])n2p[fn+"|"+ln]=pm;
    if(!n2p[fn+"|"])n2p[fn+"|"]=pm;
  });
  return n2p;
}
function athKey(a,n2p){
  if(a.athlete_id)return "id:"+a.athlete_id;
  if(a.profile_medium)return a.profile_medium;
  var fn=a.firstname||"",ln=a.lastname||"";
  return n2p[hasLetter(ln)?fn+"|"+ln:fn+"|"]||fn+"|"+ln;
}
function monthKey(d){return d.getFullYear()+"-"+("0"+(d.getMonth()+1)).slice(-2);}
// Months of the year that have started; future months are left out.
function yearWindow(year,now){
  var months=[],current=monthKey(now);
  for(var i=0;i<12;i++){
    var key=String(year)+"-"+("0"+(i+1)).slice(-2);
    if(key>current)break;
    months.push({key:key,label:MONTHS[i]+" "+year});
  }
  return months;
}
function clubSportIcon(sport){
  sport=String(sport||"").toLowerCase();
  if(sport.indexOf("cycl")>=0)return "🚴";
  if(sport.indexOf("run")>=0)return "🏃";
  return "🏆";
}
function topThree(acts,month,n2p){
  var map={};
  acts.forEach(function(a){
    if(!a.date||a.date.slice(0,7)!==month)return;
    var key=athKey(a,n2p);
    if(!map[key])map[key]={key:key,firstname:a.firstname||"",lastname:a.lastname||"",distance:0};
    else map[key].lastname=pickLastname(map[key].lastname,a.lastname||"");
    map[key].distance+=Number(a.distance)||0;
  });
  return Object.keys(map).map(function(key){return map[key];})
    .sort(function(a,b){return b.distance-a.distance||((a.firstname+" "+a.lastname).localeCompare(b.firstname+" "+b.lastname));})
    .slice(0,3);
}
function podiumLeaders(acts,months,n2p){
  var standings={};
  months.forEach(function(month){
    topThree(acts,month.key,n2p).forEach(function(person,index){
      var row=standings[person.key];
      if(!row)row=standings[person.key]={key:person.key,firstname:person.firstname,lastname:person.lastname,first:0,second:0,third:0,points:0};
      else row.lastname=pickLastname(row.lastname,person.lastname);
      if(index===0){row.first++;row.points+=3;}
      else if(index===1){row.second++;row.points+=2;}
      else{row.third++;row.points++;}
    });
  });
  return Object.keys(standings).map(function(key){return standings[key];})
    .sort(function(a,b){return b.points-a.points||b.first-a.first||b.second-a.second||b.third-a.third||
      ((a.firstname+" "+a.lastname).localeCompare(b.firstname+" "+b.lastname));})
    .slice(0,5);
}
// Note for a club whose history starts inside the period, or that has no data in it.
// Months without activities in an older club are not missing data.
function podiumCoverage(acts,months){
  if(!months.length)return null;
  var covered={},earliest="";
  months.forEach(function(month){covered[month.key]=false;});
  (acts||[]).forEach(function(activity){
    if(!activity.date)return;
    var key=activity.date.slice(0,7);
    if(!earliest||key<earliest)earliest=key;
    if(Object.prototype.hasOwnProperty.call(covered,key))covered[key]=true;
  });
  var count=Object.keys(covered).filter(function(key){return covered[key];}).length;
  if(count===months.length||(count&&earliest<months[0].key))return null;
  var first=null;
  for(var i=0;i<months.length;i++){
    if(covered[months[i].key]){first=months[i];break;}
  }
  return {count:count,first:first};
}
function renderPodiumSummary(clubs,months,year,now){
  var period=" "+year;
  if(+year===now.getFullYear())period+=months.length?" through "+MONTHS[months.length-1]+" (completed months)":" (no completed month yet)";
  var html='<div class="podium-section"><h2 id="podium-heading">Podium standings</h2>'+
    '<p class="podium-note">Top 5 by points across'+period+' · 1st = 3 points, 2nd = 2, 3rd = 1. Clubs whose data starts during this period show their start month.</p>'+
    '<div class="podium-legend" aria-label="Bar chart legend">'+
    '<span><i class="podium-key podium-first"></i>1st-place points</span>'+
    '<span><i class="podium-key podium-second"></i>2nd-place points</span>'+
    '<span><i class="podium-key podium-third"></i>3rd-place points</span></div><div class="podium-grid">';
  clubs.forEach(function(club){
    var leaders=podiumLeaders(club.activities,months,club.n2p);
    var coverage=podiumCoverage(club.activities,months);
    html+='<section class="podium-card" aria-label="'+esc(club.title)+' podium standings">'+
      '<h3 class="podium-club">'+clubSportIcon(club.sport)+' '+esc(club.title)+'</h3>';
    if(coverage){
      if(coverage.first){
        html+='<div class="podium-coverage">Data available since '+esc(coverage.first.label)+' ('+coverage.count+' of '+months.length+' months)</div>';
      }else{
        html+='<div class="podium-coverage">No activity data in this period.</div>';
      }
    }
    if(!leaders.length){
      html+='<div class="empty">No podium results in this period.</div>';
    }else{
      var maxPoints=leaders[0].points||1;
      leaders.forEach(function(person,index){
        var name=(person.firstname+" "+person.lastname).trim()||"Unknown athlete";
        var contributions=[
          {className:"podium-first",points:person.first*3},
          {className:"podium-second",points:person.second*2},
          {className:"podium-third",points:person.third}
        ];
        var barLabel=name+": "+person.first+" first-place, "+person.second+" second-place, "+person.third+" third-place finishes";
        html+='<div class="podium-person"><div class="podium-person-head">'+
          '<span class="podium-rank">'+(index+1)+'.</span><span class="podium-name">'+esc(name)+'</span>'+
          '<strong class="podium-points">'+person.points+' pts</strong></div>'+
          '<div class="podium-place-counts"><span>1st: '+person.first+'</span><span>2nd: '+person.second+'</span><span>3rd: '+person.third+'</span></div>'+
          '<div class="podium-bar" role="img" aria-label="'+esc(barLabel)+'">'+
          contributions.map(function(part){return '<span class="'+part.className+'" style="width:'+((part.points/maxPoints)*100).toFixed(1)+'%"></span>';}).join("")+
          '</div></div>';
      });
    }
    html+='</section>';
  });
  return html+'</div></div>';
}
function topFiveKm(acts,year,n2p){
  var map={};
  acts.forEach(function(a){
    if(!a.date||a.date.slice(0,4)!==String(year))return;
    var k=athKey(a,n2p);
    if(!map[k])map[k]={fn:a.firstname||"",ln:a.lastname||"",dist:0,cnt:0,pm:a.profile_medium||""};
    else map[k].ln=pickLastname(map[k].ln,a.lastname||"");
    map[k].dist+=Number(a.distance)||0;map[k].cnt++;
    if(a.profile_medium&&!map[k].pm)map[k].pm=a.profile_medium;
  });
  return Object.keys(map).map(function(k){return map[k];})
    .sort(function(a,b){return b.dist-a.dist||((a.fn+" "+a.ln).localeCompare(b.fn+" "+b.ln));}).slice(0,5);
}
function renderTop5Km(clubs,year){
  var html='<div class="podium-section"><h2 id="top5-heading">Top 5 by km</h2>'+
    '<p class="podium-note">Five athletes with the most distance in '+esc(year)+' for each club.</p><div class="top5-grid">';
  clubs.forEach(function(club){
    var top=topFiveKm(club.activities,year,club.n2p);
    var allTimeFirst=club.activities.reduce(function(mn,a){return a.date&&(!mn||a.date<mn)?a.date:mn;} ,'');
    var firstDate=top.length?club.activities.reduce(function(mn,a){
      return a.date&&a.date.slice(0,4)===String(year)&&(!mn||a.date<mn)?a.date:mn;
    },''):'';
    var sinceStr=(allTimeFirst&&allTimeFirst.slice(0,4)===String(year)&&firstDate)
      ? ' <span class="top5-since">since '+esc(firstDate)+'</span>' : '';
    html+='<section class="top5-card" aria-label="'+esc(club.title)+' Top 5 by km">'+
      '<h3>'+clubSportIcon(club.sport)+' '+esc(club.title)+'</h3>';
    if(!top.length){
      html+='<div class="empty">No activities in '+esc(year)+'.</div>';
    }else{
      var maxDist=top[0].dist||1;
      html+='<div class="top5-section"><div class="top5-label">Top 5 &middot; '+esc(year)+sinceStr+'</div><div class="top5-list">';
      top.forEach(function(m,i){
        var rank=i+1,pct=Math.max(5,Math.round(m.dist/maxDist*100));
        var av=m.pm?'<img class="top5-avatar" src="'+esc(m.pm)+'" alt="">':'<div class="top5-avatar-ph"></div>';
        html+='<div class="top5-item">'+
          '<span class="top5-rank'+(rank===1?' r1':'')+'">#'+rank+'</span>'+av+
          '<div style="flex:1;min-width:0"><div class="top5-name">'+esc(m.fn)+' '+esc(m.ln)+'</div>'+
          '<div class="top5-bar" style="width:'+pct+'%"></div></div>'+
          '<div style="text-align:right;flex-shrink:0"><div class="top5-dist">'+fmtKm(m.dist)+' km</div>'+
          '<div class="top5-sub">'+m.cnt+' activities</div></div></div>';
      });
      html+='</div></div>';
    }
    html+='</section>';
  });
  return html+'</div></div>';
}
var EVEREST_M=8849,EARTH_M=40075000;
var CLUB_MILESTONES_KM=[1000,2500,5000,10000,25000,50000,100000,250000,500000];
var ATH_MILESTONES_KM={ride:[1000,2500,5000],run:[250,500,1000,2000]};
var LONG_KM={ride:[50,100,150],run:[10,21,42]};
var FASTEST_MIN_M={ride:20000,run:5000};
var reviewYear=null;
function pad2(n){return ("0"+n).slice(-2);}
function fmtInt(n){return String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g," ");}
function fmtKm0(m){return fmtInt(m/1000);}
function fmtDay(d){var p=String(d||"").slice(0,10).split("-");return p.length<3?"":(+p[2])+" "+MONTHS[+p[1]-1].slice(0,3);}
function personName(p){return ((p.firstname||"")+" "+(p.lastname||"")).trim()||"Unknown athlete";}
function reviewYears(clubs){
  var seen={};
  clubs.forEach(function(c){c.activities.forEach(function(a){if(a.date)seen[a.date.slice(0,4)]=1;});});
  return Object.keys(seen).sort().reverse();
}
// Latest year with data, but in January (no completed month yet) the previous one.
function defaultYear(years,now){
  if(years.length>1&&now.getMonth()===0&&years[0]===String(now.getFullYear()))return years[1];
  return years[0]||null;
}
function yearMonthTotals(acts){
  var t=[0,0,0,0,0,0,0,0,0,0,0,0];
  acts.forEach(function(a){t[+a.date.slice(5,7)-1]+=Number(a.distance)||0;});
  return t;
}
function monthChartSvg(totals,year){
  var max=0,best=-1;
  totals.forEach(function(v,i){if(v>max){max=v;best=i;}});
  if(!max)return '';
  var s='<svg class="yr-chart" viewBox="0 0 300 100" role="img" aria-label="Distance per month in '+esc(year)+', best month '+MONTHS[best]+'">';
  totals.forEach(function(v,i){
    var h=Math.round(v/max*62),x=i*25+3,y=78-h;
    s+='<rect class="yr-bar'+(i===best?' best':'')+'" x="'+x+'" y="'+y+'" width="19" height="'+h+'" rx="2"><title>'+MONTHS[i]+': '+fmtKm0(v)+' km</title></rect>'+
      '<text x="'+(x+9.5)+'" y="90">'+MONTHS[i].slice(0,1)+'</text>';
    if(i===best)s+='<text class="yr-best-lbl" x="'+(x+9.5)+'" y="'+(y-3)+'">'+fmtKm0(v)+' km</text>';
  });
  return s+'</svg>';
}
function monthChampions(acts,year,n2p){
  var tally={};
  for(var m=1;m<=12;m++){
    var top=topThree(acts,year+"-"+pad2(m),n2p)[0];
    if(!top||!(top.distance>0))continue;
    var r=tally[top.key]||(tally[top.key]={firstname:top.firstname,lastname:top.lastname,wins:0,months:[]});
    r.lastname=pickLastname(r.lastname,top.lastname);
    r.wins++;r.months.push(MONTHS[m-1].slice(0,3));
  }
  return Object.keys(tally).map(function(k){return tally[k];})
    .sort(function(a,b){return b.wins-a.wins||personName(a).localeCompare(personName(b));});
}
// "ride" / "run" for one activity; "" for other sports, null when unknown.
function sportFamily(sport){
  sport=String(sport||"").toLowerCase();
  if(!sport)return null;
  if(sport.indexOf("ride")>=0||sport.indexOf("cycl")>=0)return "ride";
  if(sport.indexOf("run")>=0)return "run";
  return "";
}
// Club family from the club's own sport, else whichever sport it logs more of.
function clubFamily(club){
  var own=sportFamily(club.sport);
  if(own)return own;
  var runs=0,rides=0;
  club.activities.forEach(function(a){var f=sportFamily(a.sport_type);if(f==="run")runs++;else if(f==="ride")rides++;});
  return runs>rides?"run":"ride";
}
function yearAthletes(acts,n2p){
  var map={};
  acts.forEach(function(a){
    var key=athKey(a,n2p);
    var r=map[key]||(map[key]={firstname:a.firstname||"",lastname:a.lastname||"",acts:[]});
    r.lastname=pickLastname(r.lastname,a.lastname||"");
    r.acts.push(a);
  });
  return Object.keys(map).map(function(k){return map[k];});
}
function byName(a,b){return personName(a).localeCompare(personName(b));}
// Monday-based week number counted from the epoch, so consecutive weeks differ by 1.
function weekNo(date){return Math.floor((Date.parse(date.slice(0,10)+"T00:00:00Z")/864e5+3)/7);}
function weekStreaks(people){
  return people.map(function(p){
    var seen={},best=0,cur=0,prev=null;
    p.acts.forEach(function(a){seen[weekNo(a.date)]=1;});
    var weeks=Object.keys(seen).map(Number).sort(function(a,b){return a-b;});
    weeks.forEach(function(w){cur=prev!==null&&w===prev+1?cur+1:1;prev=w;if(cur>best)best=cur;});
    return {firstname:p.firstname,lastname:p.lastname,streak:best,weeks:weeks.length};
  }).filter(function(p){return p.streak>1;})
    .sort(function(a,b){return b.streak-a.streak||b.weeks-a.weeks||byName(a,b);}).slice(0,5);
}
function longDistances(people,family){
  return people.map(function(p){
    return {firstname:p.firstname,lastname:p.lastname,counts:LONG_KM[family].map(function(km){
      return p.acts.filter(function(a){
        var f=sportFamily(a.sport_type);
        return (f===null||f===family)&&(Number(a.distance)||0)>=km*1000;
      }).length;
    })};
  }).filter(function(p){return p.counts[0]>0;})
    .sort(function(a,b){return b.counts[0]-a.counts[0]||b.counts[1]-a.counts[1]||b.counts[2]-a.counts[2]||byName(a,b);}).slice(0,5);
}
// Athletes ranked by total elevation gain over the year; "virtual" is the part
// of it that comes from virtual rides.
function topClimbers(people){
  return people.map(function(p){
    var sum=0,virt=0;
    p.acts.forEach(function(a){
      var e=Number(a.total_elevation_gain)||0;
      sum+=e;
      if(String(a.sport_type||"").toLowerCase().replace(/ /g,"")==="virtualride")virt+=e;
    });
    return {firstname:p.firstname,lastname:p.lastname,elev:sum,virtual:virt,count:p.acts.length};
  }).filter(function(p){return p.elev>0;})
    .sort(function(a,b){return b.elev-a.elev||byName(a,b);}).slice(0,5);
}
function topMovingTime(people){
  return people.map(function(p){
    var time=0;
    p.acts.forEach(function(a){time+=Number(a.moving_time)||0;});
    return {firstname:p.firstname,lastname:p.lastname,time:time,count:p.acts.length};
  }).filter(function(p){return p.time>0;})
    .sort(function(a,b){return b.time-a.time||byName(a,b);}).slice(0,5);
}
// Each athlete's single activity with the most elevation gain (earliest on a tie).
function biggestClimbs(people){
  function gain(a){return Number(a.total_elevation_gain)||0;}
  return people.map(function(p){
    var top=p.acts.slice().sort(function(a,b){return gain(b)-gain(a)||String(a.date).localeCompare(String(b.date));})[0];
    return {firstname:p.firstname,lastname:p.lastname,act:top,elev:gain(top)};
  }).filter(function(p){return p.elev>0;})
    .sort(function(a,b){return b.elev-a.elev||byName(a,b);}).slice(0,5);
}
function bestMonths(people){
  return people.map(function(p){
    var t=yearMonthTotals(p.acts),m=t.indexOf(Math.max.apply(null,t));
    return {firstname:p.firstname,lastname:p.lastname,month:m,distance:t[m]};
  }).filter(function(p){return p.distance>0;})
    .sort(function(a,b){return b.distance-a.distance||byName(a,b);});
}
// Same calendar window in both years. The first day of a club's history is left
// out: the initial import stamps older activities with that date. Returns null
// when the previous year has nothing to compare with.
function yearComparison(club,year,now){
  var prev=String(year-1),first="";
  club.activities.forEach(function(a){if(a.date&&(!first||a.date<first))first=a.date;});
  if(!first||first.slice(0,4)>prev)return null;
  var from="01-01",to="12-31";
  if(first.slice(0,4)===prev){
    var next=new Date(Date.parse(first.slice(0,10)+"T00:00:00Z")+864e5).toISOString();
    if(next.slice(0,4)!==prev)return null;
    from=next.slice(5,10);
  }
  if(now.getFullYear()===+year)to=pad2(now.getMonth()+1)+"-"+pad2(now.getDate());
  if(from>to)return null;
  function sum(y){
    var r={distance:0,time:0,count:0,athletes:0},ath={};
    club.activities.forEach(function(a){
      if(!a.date||a.date.slice(0,4)!==y)return;
      var md=a.date.slice(5,10);
      if(md<from||md>to)return;
      r.distance+=Number(a.distance)||0;r.time+=Number(a.moving_time)||0;r.count++;ath[athKey(a,club.n2p)]=1;
    });
    r.athletes=Object.keys(ath).length;
    return r;
  }
  var before=sum(prev);
  return before.count?{prev:prev,from:from,to:to,before:before,current:sum(String(year))}:null;
}
function renderComparison(cmp){
  if(!cmp)return '';
  function row(label,cur,old,unit){
    if(!cur&&!old)return '';
    var pct=old?Math.round((cur-old)/old*100):null;
    return '<li><strong>'+label+'</strong> '+fmtInt(cur)+unit+' <span>vs '+fmtInt(old)+unit+
      (pct===null?'':' &middot; '+(pct>0?'+':'')+pct+'%')+'</span></li>';
  }
  return '<div class="yr-sub">Compared with '+esc(cmp.prev)+' &middot; '+fmtDay(cmp.prev+"-"+cmp.from)+' &ndash; '+fmtDay(cmp.prev+"-"+cmp.to)+'</div><ul class="yr-list yr-compare">'+
    row('Distance',cmp.current.distance/1000,cmp.before.distance/1000,' km')+
    row('Activities',cmp.current.count,cmp.before.count,'')+
    row('Moving time',cmp.current.time/3600,cmp.before.time/3600,' h')+
    row('Athletes',cmp.current.athletes,cmp.before.athletes,'')+'</ul>';
}
function renderAthleteStats(acts,n2p,family){
  var people=yearAthletes(acts,n2p),html='';
  var streaks=weekStreaks(people);
  if(streaks.length)html+='<div class="yr-sub">Consistency</div><ul class="yr-list yr-streaks">'+streaks.map(function(p){
    return '<li>&#128293; '+esc(personName(p))+' &mdash; '+p.streak+' weeks in a row <span>'+p.weeks+' active weeks</span></li>';
  }).join("")+'</ul>';
  var movers=topMovingTime(people);
  if(movers.length)html+='<div class="yr-sub">Top 5 by moving time</div><ul class="yr-list yr-moving-time">'+movers.map(function(p){
    var seconds=Math.round(p.time),hours=Math.floor(seconds/3600),minutes=Math.floor((seconds%3600)/60);
    var duration=hours+' h'+(minutes?' '+minutes+' m':'');
    return '<li>&#9201; '+esc(personName(p))+' &mdash; '+duration+' <span>'+p.count+' '+(p.count===1?'activity':'activities')+'</span></li>';
  }).join("")+'</ul>';
  var longs=longDistances(people,family);
  if(longs.length)html+='<div class="yr-sub">Long '+(family==="run"?'runs':'rides')+'</div><ul class="yr-list yr-long">'+longs.map(function(p){
    return '<li>&#128207; '+esc(personName(p))+' &mdash; '+LONG_KM[family].map(function(km,i){return p.counts[i]?p.counts[i]+'&times; '+km+'+ km':'';}).filter(Boolean).join(" &middot; ")+'</li>';
  }).join("")+'</ul>';
  var climbers=topClimbers(people);
  if(climbers.length)html+='<div class="yr-sub">Top climbers of the year</div><ul class="yr-list yr-climbers">'+climbers.map(function(p){
    return '<li>&#9968; '+esc(personName(p))+' &mdash; '+fmtInt(p.elev)+' m <span>'+p.count+' '+(p.count===1?'activity':'activities')+
      (p.virtual>0?' &middot; including virtual rides ('+fmtInt(p.virtual)+' m)':'')+'</span></li>';
  }).join("")+'</ul>';
  var climbs=biggestClimbs(people);
  if(climbs.length)html+='<div class="yr-sub">Biggest climbs in one activity</div><ul class="yr-list yr-climbs">'+climbs.map(function(p){
    return '<li>&#127956; '+esc(personName(p))+' &mdash; '+fmtInt(p.elev)+' m <span>'+[esc(fmtDay(p.act.date)),esc(p.act.sport_type),fmtKm(p.act.distance)+' km'].filter(Boolean).join(" &middot; ")+'</span></li>';
  }).join("")+'</ul>';
  var best=bestMonths(people);
  function bestLi(p){return '<li>&#128197; '+esc(personName(p))+' &mdash; '+fmtKm0(p.distance)+' km <span>'+MONTHS[p.month].slice(0,3)+'</span></li>';}
  if(best.length)html+='<div class="yr-sub">Best month per athlete</div><ul class="yr-list yr-best">'+best.slice(0,8).map(bestLi).join("")+'</ul>'+
    (best.length>8?'<details class="yr-more"><summary>+'+(best.length-8)+' more</summary><ul class="yr-list">'+best.slice(8).map(bestLi).join("")+'</ul></details>':'');
  return html;
}
function yearMilestones(acts,n2p,family){
  var athKm=ATH_MILESTONES_KM[family];
  var sorted=acts.slice().sort(function(a,b){return String(a.date).localeCompare(String(b.date));});
  var club=0,clubHit={},ath={},names={};
  sorted.forEach(function(a){
    var d=Number(a.distance)||0,key=athKey(a,n2p);
    club+=d;
    CLUB_MILESTONES_KM.forEach(function(t){if(!clubHit[t]&&club>=t*1000)clubHit[t]=a.date;});
    var r=ath[key]||(ath[key]={total:0,hit:{}});
    r.total+=d;
    athKm.forEach(function(t){if(!r.hit[t]&&r.total>=t*1000)r.hit[t]=a.date;});
    var n=names[key]||(names[key]={firstname:a.firstname||"",lastname:a.lastname||""});
    n.lastname=pickLastname(n.lastname,a.lastname||"");
  });
  var clubList=CLUB_MILESTONES_KM.filter(function(t){return clubHit[t];}).map(function(t){return {km:t,date:clubHit[t]};});
  var next=null;
  CLUB_MILESTONES_KM.some(function(t){if(!clubHit[t]){next={km:t,left:t*1000-club};return true;}return false;});
  var athList=[];
  Object.keys(ath).forEach(function(k){
    for(var i=athKm.length-1;i>=0;i--){
      var t=athKm[i];
      if(ath[k].hit[t]){athList.push({name:personName(names[k]),km:t,date:ath[k].hit[t]});break;}
    }
  });
  athList.sort(function(a,b){return b.km-a.km||String(a.date).localeCompare(String(b.date));});
  return {club:clubList,next:next,athletes:athList};
}
function yearRecords(acts,family){
  var longest=null,fastest=null,climb=null,fastSpd=0;
  acts.forEach(function(a){
    var d=Number(a.distance)||0,t=Number(a.moving_time)||0,e=Number(a.total_elevation_gain)||0;
    if(d>(longest?longest.distance:0))longest=a;
    if(e>(climb?climb.total_elevation_gain:0))climb=a;
    // Minimum distance keeps short sprints out: 20 km for rides, 5 km for other sports.
    var f=sportFamily(a.sport_type);
    if(f===null)f=family;
    if(t>0&&d>=(f==="ride"?FASTEST_MIN_M.ride:FASTEST_MIN_M.run)){var s=d/t*3.6;if(s>fastSpd){fastSpd=s;fastest=a;}}
  });
  return {longest:longest,fastest:fastest,fastSpd:fastSpd,climb:climb};
}
function recordLi(icon,label,a,val){
  if(!a)return '';
  return '<li>'+icon+' <strong>'+label+'</strong> '+esc(personName(a))+' &mdash; '+val+' <span>'+esc(fmtDay(a.date))+(a.sport_type?' · '+esc(a.sport_type):'')+'</span></li>';
}
function renderYearReview(clubs,year,now){
  var years=reviewYears(clubs);
  if(!years.length)return '';
  var html='<div class="podium-section"><div class="yr-head"><h2 id="yr-heading">Year in review</h2></div>'+
    '<p class="yr-note">Season totals, month champions, consistency, long distances, top climbers, biggest climbs, milestones and single-activity records for the selected year. Fastest counts rides from 20 km and other activities from 5 km.</p><div class="yr-grid">';
  clubs.forEach(function(club){
    var acts=club.activities.filter(function(a){return a.date&&a.date.slice(0,4)===String(year);});
    html+='<section class="yr-card" aria-label="'+esc(club.title)+' year in review"><h3 class="yr-club">'+clubSportIcon(club.sport)+' '+esc(club.title)+'</h3>';
    if(!acts.length){html+='<div class="empty">No activities in '+esc(year)+'.</div></section>';return;}
    var dist=0,elev=0,family=clubFamily(club);
    acts.forEach(function(a){dist+=Number(a.distance)||0;elev+=Number(a.total_elevation_gain)||0;});
    var earth=dist/EARTH_M*100;
    html+='<div class="yr-tiles">'+
      '<div class="yr-tile"><b>'+fmtKm0(dist)+' km</b><span>'+earth.toFixed(1)+'% of Earth&rsquo;s circumference</span></div>'+
      '<div class="yr-tile"><b>'+fmtInt(elev)+' m</b><span>'+(elev/EVEREST_M).toFixed(1)+'&times; Mount Everest</span></div></div>';
    html+='<div class="yr-sub">Distance per month</div>'+monthChartSvg(yearMonthTotals(acts),year);
    html+=renderComparison(yearComparison(club,year,now));
    var champs=monthChampions(acts,year,club.n2p);
    html+='<div class="yr-sub">Month champions</div>';
    html+=champs.length?'<ul class="yr-list">'+champs.map(function(c){
      return '<li>&#127942; '+esc(personName(c))+' &mdash; '+c.wins+' '+(c.wins===1?'month':'months')+' <span>'+esc(c.months.join(", "))+'</span></li>';
    }).join("")+'</ul>':'<div class="empty">&mdash;</div>';
    html+=renderAthleteStats(acts,club.n2p,family);
    var ms=yearMilestones(acts,club.n2p,family);
    html+='<div class="yr-sub">Milestones</div><ul class="yr-list">';
    ms.club.slice(-3).forEach(function(m){html+='<li>&#127937; Club passed '+fmtInt(m.km)+' km <span>'+esc(fmtDay(m.date))+'</span></li>';});
    if(ms.next)html+='<li>&#127919; '+fmtKm0(ms.next.left)+' km to '+fmtInt(ms.next.km)+' km</li>';
    ms.athletes.slice(0,8).forEach(function(m){html+='<li>&#127941; '+esc(m.name)+' reached '+fmtInt(m.km)+' km <span>'+esc(fmtDay(m.date))+'</span></li>';});
    if(ms.athletes.length>8)html+='<li><span>+'+(ms.athletes.length-8)+' more</span></li>';
    html+='</ul>';
    var rec=yearRecords(acts,family);
    html+='<div class="yr-sub">Hall of fame</div><ul class="yr-list">'+
      recordLi('&#128207;','Longest',rec.longest,fmtKm(rec.longest&&rec.longest.distance)+' km')+
      recordLi('&#9889;','Fastest',rec.fastest,rec.fastSpd.toFixed(1)+' km/h')+
      recordLi('&#127956;','Highest climb',rec.climb,fmtInt(rec.climb&&rec.climb.total_elevation_gain)+' m')+'</ul></section>';
  });
  return html+'</div></div>';
}
function fmtKm(m){return ((Number(m)||0)/1000).toFixed(1);}
function rankList(people){
  if(!people.length)return '<span class="empty">—</span>';
  return '<div class="rank-list">'+people.map(function(person,i){
    var name=(person.firstname+" "+person.lastname).trim()||"Unknown athlete";
    return '<div class="rank-entry"><span class="rank">'+(i+1)+'.</span> '+esc(name)+'</div>';
  }).join("")+'</div>';
}
function render(now){
  if(!DATA)return;
  var today=now||new Date();
  var clubs=DATA.clubs||[];
  var clubData=clubs.map(function(club){
    var acts=club.activities||[];
    var title=club.club&&club.club.name?club.club.name:"Club "+(club.clubId||"");
    return {activities:acts,n2p:buildAthReg(acts),title:title,sport:club.club&&club.club.sport_type||""};
  });
  var yrs=reviewYears(clubData);
  if(yrs.indexOf(String(reviewYear))<0)reviewYear=defaultYear(yrs,today);
  var yearSelect=document.getElementById("year-select");
  if(yearSelect){
    yearSelect.innerHTML=yrs.map(function(y){return '<option value="'+y+'"'+(y===String(reviewYear)?' selected':'')+'>'+y+'</option>';}).join("");
    yearSelect.onchange=function(){reviewYear=yearSelect.value;render(today);};
  }
  var year=String(reviewYear||today.getFullYear());
  var months=yearWindow(year,today);
  // The running month is not final, so it earns no podium points yet.
  var completed=months.filter(function(m){return m.key<monthKey(today);});
  podiumSummary.innerHTML=renderPodiumSummary(clubData,completed,year,today);
  document.getElementById("top5-km").innerHTML=renderTop5Km(clubData,year);
  yearReview.innerHTML=reviewYear?renderYearReview(clubData,reviewYear,now||new Date()):'';
  var html='<div class="table-wrap"><table class="monthly-table"><thead><tr><th>Month</th>';
  clubData.forEach(function(club){
    html+='<th><div class="club-head"><span>'+clubSportIcon(club.sport)+'</span><span>'+
      esc(club.title)+'<small>Top 3 by distance</small></span></div></th>';
  });
  html+='</tr></thead><tbody>';
  months.forEach(function(month){
    html+='<tr><th scope="row">'+esc(month.label)+'</th>';
    clubData.forEach(function(club){
      html+='<td>'+rankList(topThree(club.activities,month.key,club.n2p))+'</td>';
    });
    html+='</tr>';
  });
  html+='</tbody></table></div>';
  board.innerHTML=html;
  meta.textContent="Top three athletes by distance for each club · "+year+" calendar year · "+clubs.length+" club(s)";
}
function loadData(){
  return fetch("activities.json",{cache:"no-cache"})
    .then(function(r){if(!r.ok)throw new Error("HTTP "+r.status);return r.json();})
    .then(function(d){DATA=d;render();})
    .catch(function(err){meta.className="meta error";meta.textContent="Failed to load activities.json ("+err.message+").";});
}
loadData();
window.onDataChanged=loadData;
</script>
</body>
</html>
HTML

log "wrote $WEB_DIR/monthly.html"
