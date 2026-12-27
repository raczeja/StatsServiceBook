# strava-my-html-year.sh — sourced by strava-render-pages.sh.
# Writes $WEB_DIR/year.html (personal year in review).
# Quoted heredoc: nothing shell-expanded; all data flows through activities.json
# (plus the read-only GETs of the ride-goals, bike-service and bike-assign CGIs).

cat > "$WEB_DIR/year.html" <<'HTML'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<script>var t=localStorage.getItem('theme');if(t)document.documentElement.dataset.theme=t;</script>
<title>Year in Review</title>
<link rel="icon" href="data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCA2NCA2NCIgd2lkdGg9IjY0IiBoZWlnaHQ9IjY0IiByb2xlPSJpbWciIGFyaWEtbGFiZWw9IlN0YXRzU2VydmljZUJvb2siPgogIDxkZWZzPgogICAgPGNsaXBQYXRoIGlkPSJjbGlwIj4KICAgICAgPGNpcmNsZSBjeD0iMzIiIGN5PSIzMiIgcj0iMzAiLz4KICAgIDwvY2xpcFBhdGg+CiAgICA8bGluZWFyR3JhZGllbnQgaWQ9ImJnIiB4MT0iMCIgeTE9IjAiIHgyPSIwIiB5Mj0iMSI+CiAgICAgIDxzdG9wIG9mZnNldD0iMCUiIHN0b3AtY29sb3I9IiMyYTJhMmEiLz4KICAgICAgPHN0b3Agb2Zmc2V0PSIxMDAlIiBzdG9wLWNvbG9yPSIjMTExMTExIi8+CiAgICA8L2xpbmVhckdyYWRpZW50PgogIDwvZGVmcz4KCiAgPCEtLSBCYWNrZ3JvdW5kIGNpcmNsZSAtLT4KICA8Y2lyY2xlIGN4PSIzMiIgY3k9IjMyIiByPSIzMiIgZmlsbD0idXJsKCNiZykiLz4KCiAgPGcgY2xpcC1wYXRoPSJ1cmwoI2NsaXApIj4KCiAgICA8IS0tIEFyZWEgZmlsbCB1bmRlciB0aGUgcm91dGUgbGluZSAtLT4KICAgIDxwb2x5Z29uCiAgICAgIHBvaW50cz0iNCw0NiAxMyw0NiAxOSwzMiAyNSw0MCAzMiwxOCAzOSwzMiA0NSwyNSA1MSwzMiA2MCwzMiA2MCw1NiA0LDU2IgogICAgICBmaWxsPSIjZmM0YzAyIiBmaWxsLW9wYWNpdHk9IjAuMTUiLz4KCiAgICA8IS0tIFJvdXRlIC8gZWxldmF0aW9uIHByb2ZpbGUg4oCUIHRoZSBjb3JlIGZlYXR1cmUgLS0+CiAgICA8cG9seWxpbmUKICAgICAgcG9pbnRzPSI0LDQ2IDEzLDQ2IDE5LDMyIDI1LDQwIDMyLDE4IDM5LDMyIDQ1LDI1IDUxLDMyIDYwLDMyIgogICAgICBmaWxsPSJub25lIgogICAgICBzdHJva2U9IiNmYzRjMDIiCiAgICAgIHN0cm9rZS13aWR0aD0iMy4yIgogICAgICBzdHJva2UtbGluZWNhcD0icm91bmQiCiAgICAgIHN0cm9rZS1saW5lam9pbj0icm91bmQiLz4KCiAgICA8IS0tIEdQUyAvIHN0YXJ0IGRvdCAtLT4KICAgIDxjaXJjbGUgY3g9IjQiIGN5PSI0NiIgcj0iMi41IiBmaWxsPSIjZmM0YzAyIi8+CgogICAgPCEtLSBGaW5pc2ggLyBjdXJyZW50LXBvc2l0aW9uIGRvdCAtLT4KICAgIDxjaXJjbGUgY3g9IjYwIiBjeT0iMzIiIHI9IjIuNSIgZmlsbD0iI2ZjNGMwMiIvPgoKICA8L2c+CgogIDwhLS0gV2lGaSBzaWduYWwgYXJjcyDigJQgdG9wLXJpZ2h0LCByZXByZXNlbnRzIHRoZSByb3V0ZXIgLS0+CiAgPHBhdGggZD0iTTQzLDEzIFE1MCw3ICA1NywxMyIgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjZmM0YzAyIiBzdHJva2Utd2lkdGg9IjEuOCIgc3Ryb2tlLWxpbmVjYXA9InJvdW5kIiBvcGFjaXR5PSIwLjQ1Ii8+CiAgPHBhdGggZD0iTTQ2LDE3IFE1MCwxMyA1NCwxNyIgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjZmM0YzAyIiBzdHJva2Utd2lkdGg9IjEuOCIgc3Ryb2tlLWxpbmVjYXA9InJvdW5kIiBvcGFjaXR5PSIwLjc1Ii8+CiAgPGNpcmNsZSBjeD0iNTAiIGN5PSIyMSIgcj0iMi4yIiBmaWxsPSIjZmM0YzAyIi8+CgogIDwhLS0gT3V0ZXIgcmluZyAtLT4KICA8Y2lyY2xlIGN4PSIzMiIgY3k9IjMyIiByPSIzMSIgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjZmM0YzAyIiBzdHJva2Utd2lkdGg9IjAuOCIgc3Ryb2tlLW9wYWNpdHk9IjAuMzUiLz4KPC9zdmc+Cg==" type="image/svg+xml">
<style>
:root{--bg:#fafafa;--surface:#fff;--text:#222;--text-2:#444;--text-3:#666;--text-4:#888;--text-5:#999;--text-7:#777;--border:#eee;--border-2:#ccc;--row-alt:#fafafa;--accent:#fc4c02;--accent-light:#fc9172;--select-bg:#fff;--tooltip-bg:rgba(20,20,20,.92);--hi-row:#fff5f0;--avg-line:#f5c400;--text-6:#555}
@media(prefers-color-scheme:dark){:root{--bg:#121212;--surface:#1e1e1e;--text:#e0e0e0;--text-2:#b0b0b0;--text-3:#909090;--text-4:#6a6a6a;--text-5:#606060;--text-7:#707070;--border:#2a2a2a;--border-2:#3a3a3a;--row-alt:#1a1a1a;--select-bg:#1e1e1e;--tooltip-bg:rgba(10,10,10,.95);--hi-row:#1f1108;--text-6:#a0a0a0}}
[data-theme=light]{--bg:#fafafa;--surface:#fff;--text:#222;--text-2:#444;--text-3:#666;--text-4:#888;--text-5:#999;--text-7:#777;--border:#eee;--border-2:#ccc;--row-alt:#fafafa;--select-bg:#fff;--tooltip-bg:rgba(20,20,20,.92);--hi-row:#fff5f0;--text-6:#555}
[data-theme=dark]{--bg:#121212;--surface:#1e1e1e;--text:#e0e0e0;--text-2:#b0b0b0;--text-3:#909090;--text-4:#6a6a6a;--text-5:#606060;--text-7:#707070;--border:#2a2a2a;--border-2:#3a3a3a;--row-alt:#1a1a1a;--select-bg:#1e1e1e;--tooltip-bg:rgba(10,10,10,.95);--hi-row:#1f1108;--text-6:#a0a0a0}
:root{--s1:#fc4c02;--s2:#2a78d6;--s3:#1baf7a;--s4:#8a5cd6;--l0:#ececec;--l1:#fdd0bb;--l2:#fc9f78;--l3:#ee5a1c;--l4:#a83200;--good:#1a7f37;--bad:#c62828}
@media(prefers-color-scheme:dark){:root{--s2:#3987e5;--s3:#199e70;--s4:#9085e9;--l0:#2a2a2a;--l1:#5a2410;--l2:#96380f;--l3:#dd5416;--l4:#ffa27a;--good:#4caf72;--bad:#ef9a9a}}
[data-theme=light]{--s2:#2a78d6;--s3:#1baf7a;--s4:#8a5cd6;--l0:#ececec;--l1:#fdd0bb;--l2:#fc9f78;--l3:#ee5a1c;--l4:#a83200;--good:#1a7f37;--bad:#c62828}
[data-theme=dark]{--s2:#3987e5;--s3:#199e70;--s4:#9085e9;--l0:#2a2a2a;--l1:#5a2410;--l2:#96380f;--l3:#dd5416;--l4:#ffa27a;--good:#4caf72;--bad:#ef9a9a}
body{font-family:system-ui,Arial,sans-serif;margin:2rem auto;max-width:1100px;padding:0 1rem;background:var(--bg);color:var(--text)}
h1{margin:0 0 .25rem;font-size:1.6rem}
h2{font-size:.78rem;font-weight:700;margin:1.6rem 0 .5rem;color:var(--text-4);text-transform:uppercase;letter-spacing:.06em}
a{color:var(--accent)}
.meta{color:var(--text-3);font-size:.85rem;margin:.4rem 0 .75rem}
.nav{margin:.25rem 0 1rem;display:flex;flex-wrap:wrap;gap:.4rem}.nav a{padding:.4rem .75rem;background:#fc4c02;color:#fff;text-decoration:none;border-radius:.4rem;font-size:.85rem;font-weight:600;flex:0 0 auto;text-align:center}.nav a:hover{background:#e34402}
.filters{display:flex;flex-wrap:wrap;gap:.6rem;align-items:center;margin:.5rem 0 .85rem}
select{font:inherit;padding:.35rem .5rem;border:1px solid var(--border-2);border-radius:.4rem;background:var(--select-bg);color:var(--text);cursor:pointer}
.kpis{display:grid;grid-template-columns:repeat(auto-fill,minmax(145px,1fr));gap:.5rem;margin:.25rem 0 .5rem}
.kpi{background:var(--surface);box-shadow:0 1px 3px rgba(0,0,0,.08);border-radius:.5rem;padding:.65rem .85rem}
.kpi .k{font-size:.68rem;text-transform:uppercase;letter-spacing:.05em;color:var(--text-5);font-weight:600}
.kpi .v{font-size:1.5rem;font-weight:700;font-variant-numeric:tabular-nums;color:var(--accent);line-height:1.2;margin:.05rem 0}
.kpi .s{font-size:.75rem;color:var(--text-7)}
table{border-collapse:collapse;width:100%;background:var(--surface);box-shadow:0 1px 3px rgba(0,0,0,.08);margin:.25rem 0}
th,td{padding:.42rem .65rem;text-align:left;border-bottom:1px solid var(--border);white-space:nowrap}
th{background:#fc4c02;color:#fff}
td.num{text-align:right;font-variant-numeric:tabular-nums}
tr:nth-child(even) td{background:var(--row-alt)}
tr.hi td{background:var(--hi-row)!important;font-weight:600}
.now-badge{display:inline-block;font-size:.6rem;font-weight:700;color:#fff;background:var(--accent);border-radius:.2rem;padding:0 .3rem;vertical-align:middle;margin-left:.35rem;line-height:1.6}
tr.now-row td:first-child{border-left:2px solid var(--accent)}
.muted{color:var(--text-4);font-size:.85rem}
.chart-box{background:var(--surface);box-shadow:0 1px 3px rgba(0,0,0,.08);border-radius:.5rem;padding:.65rem .9rem;margin:.25rem 0}
.chart-box h3{margin:0 0 .4rem;font-size:.75rem;color:var(--text-4);font-weight:700;text-transform:uppercase;letter-spacing:.05em}
svg.bar{width:100%;display:block}
.recs{display:grid;grid-template-columns:repeat(auto-fill,minmax(230px,1fr));gap:.5rem;margin:.25rem 0}
.rec{background:var(--surface);box-shadow:0 1px 3px rgba(0,0,0,.08);border-radius:.5rem;padding:.6rem .85rem}
.rec .rl{font-size:.68rem;text-transform:uppercase;letter-spacing:.05em;color:var(--text-5);font-weight:600}
.rec .rv{font-size:1.2rem;font-weight:700;color:var(--accent);font-variant-numeric:tabular-nums;margin:.1rem 0}
.rec .rs{font-size:.78rem;color:var(--text-3);white-space:pre-line}
#tip{display:none;position:fixed;background:var(--tooltip-bg);color:#fff;padding:.42rem .7rem;
     border-radius:.4rem;font-size:.8rem;pointer-events:none;z-index:100;
     white-space:pre;line-height:1.65;box-shadow:0 2px 8px rgba(0,0,0,.3)}
.empty{color:var(--text-4);padding:.4rem 0;font-size:.9rem}
#pbar{position:fixed;top:0;left:0;width:0;height:3px;background:var(--accent);z-index:9999;pointer-events:none}
#theme-tog{margin-left:auto;flex-shrink:0;background:none;border:none;font-size:1.2rem;cursor:pointer;line-height:1;padding:.2rem .4rem;border-radius:.3rem;color:var(--text-3)}
@media(max-width:640px){body{margin:.75rem auto}#hdr{flex-wrap:wrap}h1{font-size:1.1rem}.kpis{grid-template-columns:repeat(auto-fill,minmax(120px,1fr))}.recs{grid-template-columns:repeat(2,1fr)}}
.up{color:var(--good)}.down{color:var(--bad)}
.fun{font-size:.95rem;margin:.6rem 0;color:var(--text-2)}
.fun b{color:var(--text)}
.sub{font-size:.78rem;font-weight:400;text-transform:none;letter-spacing:0;color:var(--text-3)}
.scroll{overflow-x:auto}
#cal svg,#cum svg{display:block}
#cal a rect:hover{stroke:var(--text);stroke-width:1.5}
.legend{display:flex;flex-wrap:wrap;gap:.35rem .9rem;align-items:center;font-size:.78rem;color:var(--text-3);margin-top:.45rem}
.legend i{display:inline-block;width:14px;height:3px;border-radius:2px;vertical-align:middle;margin-right:.35rem}
.legend i.box{width:11px;height:11px;margin:0 1px}
.legend i.goal{height:0;border-top:2px dashed var(--text-3);border-radius:0}
details{margin:.45rem 0 0;font-size:.82rem;color:var(--text-3)}
summary{cursor:pointer}
.bikebar{display:grid;grid-template-columns:minmax(80px,10rem) 1fr auto;gap:.6rem;align-items:center;font-size:.88rem;margin:.4rem 0}
.bikebar .trk{height:10px;background:var(--border);border-radius:4px;overflow:hidden}
.bikebar .fil{height:100%;background:var(--accent);border-radius:4px}
@media(min-width:641px){.kpis{grid-template-columns:repeat(auto-fit,minmax(185px,1fr))}}
@media(max-width:640px){.bikebar{grid-template-columns:1fr auto}.bikebar .trk{grid-column:1/-1;grid-row:2}}
</style>
<script src="offline.js"></script>
</head>
<body>
<div id="pbar"></div>
<div id="tip"></div>
<div id="hdr" style="display:flex;align-items:center;gap:.6rem;margin-bottom:.25rem"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="36" height="36" aria-hidden="true"><defs><clipPath id="clip"><circle cx="32" cy="32" r="30"/></clipPath><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" stop-color="#2a2a2a"/><stop offset="100%" stop-color="#111111"/></linearGradient></defs><circle cx="32" cy="32" r="32" fill="url(#bg)"/><g clip-path="url(#clip)"><polygon points="4,46 13,46 19,32 25,40 32,18 39,32 45,25 51,32 60,32 60,56 4,56" fill="#fc4c02" fill-opacity="0.15"/><polyline points="4,46 13,46 19,32 25,40 32,18 39,32 45,25 51,32 60,32" fill="none" stroke="#fc4c02" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round"/><circle cx="4" cy="46" r="2.5" fill="#fc4c02"/><circle cx="60" cy="32" r="2.5" fill="#fc4c02"/></g><path d="M43,13 Q50,7 57,13" fill="none" stroke="#fc4c02" stroke-width="1.8" stroke-linecap="round" opacity="0.45"/><path d="M46,17 Q50,13 54,17" fill="none" stroke="#fc4c02" stroke-width="1.8" stroke-linecap="round" opacity="0.75"/><circle cx="50" cy="21" r="2.2" fill="#fc4c02"/><circle cx="32" cy="32" r="31" fill="none" stroke="#fc4c02" stroke-width="0.8" stroke-opacity="0.35"/></svg><h1 style="margin:0">Year in review</h1><button id="theme-tog">🌙</button></div>
<div class="nav"><a href="index.html">&#8592; My Activities</a> <a href="bike.html">🔧 Bike service</a> <a href="stats.html">📊 My Stats</a> <a href="heatmap.html">&#128506; Heatmap</a> <a href="data-quality.html">&#128203; Data completeness</a> <a href="settings.html">&#9881; Settings</a> <a id="leaderboard-link" href="../" style="display:none">🏆 Club leaderboard</a></div>
<div class="meta" id="meta">Loading…</div>
<div class="filters">
  <label>Year&nbsp;<select id="yearSel"></select></label>
  <label>Sport&nbsp;<select id="sportSel"></select></label>
</div>
<div id="empty" class="empty" style="display:none"></div>
<div id="review">
<h2>The year in numbers <span class="sub" id="cmpNote"></span></h2>
<div class="kpis" id="kpis"></div>
<div class="fun" id="fun"></div>
<h2>Activity calendar <span class="sub">&mdash; km per day; click a day to open its longest activity</span></h2>
<div class="chart-box"><div class="scroll" id="cal"></div>
<div class="legend" id="calLegend"></div></div>
<h2>Distance through the year <span class="sub">&mdash; cumulative km</span></h2>
<div class="chart-box"><div id="cum"></div><div class="legend" id="cumLegend"></div>
<details><summary>Show as table</summary><div class="scroll" id="cumTable"></div></details></div>
<h2>Highlights</h2>
<div class="recs" id="highlights"></div>
<div id="mileSec"><h2>Milestones</h2><div class="recs" id="milestones"></div><div class="fun" id="nextMile"></div></div>
<div id="wxSec"><h2>Weather</h2><div class="recs" id="weather"></div></div>
<div id="bikeSec"><h2>Bikes</h2><div class="chart-box" id="bikes"></div></div>
</div>
<div class="meta" style="margin-top:1.5rem">StravaStats for OpenWrt &middot; <a href="activities.json">activities.json</a></div>

<script>
"use strict";
fetch('../',{method:'HEAD'}).then(function(r){if(r.ok){var el=document.getElementById('leaderboard-link');if(el)el.style.display='';}}).catch(function(){});
var _pbar=null,_pbarTick=null,_pbarPct=0,_pbarT0=0;
function progressStart(){
  if(!_pbar)_pbar=document.getElementById("pbar");
  clearInterval(_pbarTick);_pbarPct=0;_pbarT0=Date.now();
  _pbar.style.cssText="width:0%;opacity:1;transition:none";
  _pbarTick=setInterval(function(){
    _pbarPct+=(_pbarPct<70?3:_pbarPct<85?1:0.2);
    if(_pbarPct>90)_pbarPct=90;
    _pbar.style.transition="width .3s ease";
    _pbar.style.width=_pbarPct+"%";
  },300);
}
function _progressFinish(){
  if(!_pbar)_pbar=document.getElementById("pbar");
  clearInterval(_pbarTick);
  _pbar.style.transition="width .15s ease";
  _pbar.style.width="100%";
  setTimeout(function(){_pbar.style.transition="opacity .4s ease";_pbar.style.opacity="0";},200);
}
function progressDone(){
  var wait=350-Math.min(350,Date.now()-_pbarT0);
  if(wait>0){setTimeout(_progressFinish,wait);}else{_progressFinish();}
}
var DATA=null, ACTS=[], GOALS={}, BIKES=[], ASSIGNS={};
var selYear="", selSport="Ride";
var KEY="yearReviewFilter";
var EARTH_KM=40075, EVEREST_M=8849;
var MILESTONES=[100,250,500,1000,2500,5000,7500,10000,12500,15000,20000,25000,30000,40000];
var MON=["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"];
var MON_F=["January","February","March","April","May","June","July","August","September","October","November","December"];
var DAY=86400000;

// ---- helpers ----------------------------------------------------------------
function $(id){ return document.getElementById(id); }
function esc(s){
  return String(s==null?"":s).replace(/[&<>"']/g,function(c){
    return {"&":"&amp;","<":"&lt;",">":"&gt;","\"":"&quot;","'":"&#39;"}[c];
  });
}
function p2(n){ return n<10?"0"+n:""+n; }
function sep(s){ return String(s).replace(/\B(?=(\d{3})+(?!\d))/g," "); }
function fmtInt(n){ return sep(Math.round(n||0)); }
function fmtKm(km){ var k=Math.round((km||0)*10)/10; return k>=1000?sep(Math.round(k)):k.toFixed(1); }
function fmtH(s){ s=s||0; return Math.floor(s/3600)+"h "+p2(Math.floor(s%3600/60))+"m"; }
function today(){ var d=new Date(); return d.getFullYear()+"-"+p2(d.getMonth()+1)+"-"+p2(d.getDate()); }
// Date maths runs on UTC midnights so a DST change never shifts a day.
function utc(ds){ return Date.UTC(+ds.slice(0,4),+ds.slice(5,7)-1,+ds.slice(8,10)); }
function iso(ms){ return new Date(ms).toISOString().slice(0,10); }
function dow(ds){ return (new Date(utc(ds)).getUTCDay()+6)%7; }      // 0 = Monday
function weekOf(ds){ return iso(utc(ds)-dow(ds)*DAY); }
function fmtDay(ds){ return (+ds.slice(8,10))+" "+MON[+ds.slice(5,7)-1]; }
// Slot 0..365 in a leap calendar, so the same date lines up in every year.
function slot(ds){ return (Date.UTC(2024,+ds.slice(5,7)-1,+ds.slice(8,10))-Date.UTC(2024,0,1))/DAY; }
function daysIn(y){ return (Date.UTC(+y+1,0,1)-Date.UTC(+y,0,1))/DAY; }
function km(a){ return (a.distance||0)/1000; }
function isRide(st){ return /ride|cycl/i.test(st||""); }
function minFastKm(st){ return isRide(st)?20:5; }   // same thresholds as the club page
function sum(list,fn){ return list.reduce(function(t,a){ return t+(fn(a)||0); },0); }
function best(list,fn){
  var top=null,v=0;
  list.forEach(function(a){ var x=fn(a); if(x!=null&&(top===null||x>v)){ top=a; v=x; } });
  return top?{a:top,v:v}:null;
}
function ofYear(y){
  return ACTS.filter(function(a){
    return a.date&&a.date.slice(0,4)===String(y)&&(selSport==="All"||a.sport_type===selSport);
  });
}

// ---- tooltip ----------------------------------------------------------------
function showTip(e,txt){ var t=$("tip"); t.textContent=txt; t.style.display="block"; moveTip(e); }
function moveTip(e){
  var t=$("tip"), x=e.clientX+14;
  if(x+t.offsetWidth>window.innerWidth-6) x=Math.max(6,e.clientX-t.offsetWidth-14);
  t.style.left=x+"px"; t.style.top=(e.clientY-10)+"px";
}
function hideTip(){ $("tip").style.display="none"; }

// ---- numbers ----------------------------------------------------------------
function totals(list){
  var days={};
  list.forEach(function(a){ days[a.date]=1; });
  return {n:list.length, km:sum(list,km), secs:sum(list,function(a){return a.moving_time;}),
          elev:sum(list,function(a){return a.total_elevation_gain;}), days:Object.keys(days).length};
}
function delta(cur,prev){
  if(!prev) return "";
  var p=Math.round((cur-prev)/prev*100);
  return p===0?"&plusmn;0%":'<span class="'+(p>0?"up":"down")+'">'+(p>0?"▲ +":"▼ −")+Math.abs(p)+"%</span>";
}
function renderNumbers(acts){
  var td=today(), cur=selYear===td.slice(0,4), py=String(+selYear-1), cut=td.slice(5);
  var partial=cur&&cut!=="12-31";
  var prevActs=ofYear(py).filter(function(a){ return !partial||a.date.slice(5)<=cut; });
  var t=totals(acts), p=totals(prevActs), has=p.n>0;
  $("cmpNote").textContent=has?"— compared with "+(partial?"the same period of ":"")+py+(partial?" (to "+fmtDay(td)+")":"")
                              :"— no "+py+" data to compare with";
  var span=cur?(utc(td)-utc(selYear+"-01-01"))/DAY+1:daysIn(selYear);
  function card(k,v,c,pv,pvTxt,extra){
    return '<div class="kpi"><div class="k">'+k+'</div><div class="v">'+v+'</div>'+
      (extra?'<div class="s">'+extra+'</div>':'')+
      (has?'<div class="s">'+delta(c,pv)+' · '+py+': '+pvTxt+'</div>':'')+'</div>';
  }
  $("kpis").innerHTML=
    card("Distance",fmtKm(t.km)+" km",t.km,p.km,fmtKm(p.km)+" km")+
    card("Moving time",fmtH(t.secs),t.secs,p.secs,fmtH(p.secs))+
    card("Elevation",fmtInt(t.elev)+" m",t.elev,p.elev,fmtInt(p.elev)+" m")+
    card("Activities",fmtInt(t.n),t.n,p.n,fmtInt(p.n))+
    card("Active days",fmtInt(t.days),t.days,p.days,fmtInt(p.days),"of "+span+" days ("+Math.round(t.days/span*100)+"%)");
  $("fun").innerHTML="That is <b>"+(t.km/EARTH_KM*100).toFixed(1)+"%</b> of the way around the Earth, <b>"+
    (t.elev/EVEREST_M).toFixed(1)+" × Mount Everest</b> climbed and <b>"+(t.secs/86400).toFixed(1)+" days</b> in motion.";
}

// ---- calendar ---------------------------------------------------------------
function renderCalendar(acts){
  var by={};
  acts.forEach(function(a){
    var d=by[a.date]||(by[a.date]={km:0,n:0,top:a});
    d.km+=km(a); d.n++;
    if(km(a)>km(d.top)) d.top=a;
  });
  // Quartiles of the active days, so one huge ride does not wash out the rest.
  var v=Object.keys(by).map(function(d){return by[d].km;}).filter(function(x){return x>0;}).sort(function(a,b){return a-b;});
  function q(f){ return v.length?v[Math.min(v.length-1,Math.floor(v.length*f))]:0; }
  var cuts=[q(.25),q(.5),q(.75)];
  function level(d){ return !d?0:d.km<=0||d.km<cuts[0]?1:d.km<cuts[1]?2:d.km<cuts[2]?3:4; }
  var box=$("cal"), jan1=utc(selYear+"-01-01"), off=dow(selYear+"-01-01"), n=daysIn(selYear);
  var weeks=Math.ceil((off+n)/7), L=30, T=16;
  var step=Math.max(12,Math.min(19,Math.floor((box.clientWidth-L)/weeks)));
  var W=L+weeks*step, H=T+7*step, td=today(), s="", i;
  ["Mon","Wed","Fri"].forEach(function(l,r){
    s+='<text x="0" y="'+(T+r*2*step+step-4)+'" font-size="10" fill="var(--text-3)">'+l+'</text>';
  });
  for(i=0;i<12;i++){
    var first=(Date.UTC(+selYear,i,1)-jan1)/DAY+off;
    s+='<text x="'+(L+Math.ceil(first/7)*step)+'" y="10" font-size="10" fill="var(--text-3)">'+MON[i]+'</text>';
  }
  for(i=0;i<n;i++){
    var ds=iso(jan1+i*DAY), d=by[ds], c=off+i, tip=fmtDay(ds)+" "+selYear+"\n"+
      (d?fmtKm(d.km)+" km · "+d.n+" activit"+(d.n===1?"y":"ies")+"\n"+(d.top.name||""):"Rest day");
    var r='<rect x="'+(L+Math.floor(c/7)*step)+'" y="'+(T+c%7*step)+'" width="'+(step-2)+'" height="'+(step-2)+
      '" rx="2" fill="var(--l'+level(d)+')" data-date="'+ds+'" data-level="'+level(d)+'"'+
      (ds>td?' opacity=".4"':'')+(ds>td?'':' data-tip="'+esc(tip)+'"')+'/>';
    s+=d?'<a href="activity.html?id='+encodeURIComponent(d.top.id)+'" aria-label="'+esc(tip.replace(/\n/g,", "))+'">'+r+'</a>':r;
  }
  box.innerHTML='<svg width="'+W+'" height="'+H+'" role="group" aria-label="Activity calendar '+esc(selYear)+'">'+s+'</svg>';
  if(selYear===td.slice(0,4)) box.scrollLeft=L+slot(td)/7*step-box.clientWidth/2;
  $("calLegend").innerHTML='<span>Less '+[0,1,2,3,4].map(function(l){
    return '<i class="box" style="background:var(--l'+l+')"></i>';
  }).join("")+' More</span>';
}
(function(){
  function over(e){ var t=e.target.getAttribute&&e.target.getAttribute("data-tip"); if(t) showTip(e,t); else hideTip(); }
  $("cal").addEventListener("mousemove",over);
  $("cal").addEventListener("mouseleave",hideTip);
})();

// ---- cumulative chart -------------------------------------------------------
function cumulative(y){
  var day=[],i,acc=0,td=today(),end=String(y)===td.slice(0,4)?slot(td):365;
  for(i=0;i<=365;i++) day.push(0);
  ofYear(y).forEach(function(a){ var s=slot(a.date); day[s]+=km(a); if(s>end) end=s; });
  return {y:String(y),end:end,v:day.map(function(d){ return acc+=d; })};
}
function goalFor(y){
  if(selSport!=="Ride") return 0;                    // goals count Ride km only
  var g=GOALS[y]!=null?GOALS[y]:GOALS[String(+y-1)]; // My Stats carries last year's goal over
  return Number(g)||0;
}
function niceStep(max){
  var p=Math.pow(10,Math.floor(Math.log(max/4)/Math.LN10)), m=max/4/p;
  return (m<=1?1:m<=2?2:m<=5?5:10)*p;
}
function slotLabel(i){ return fmtDay(iso(Date.UTC(2024,0,1)+i*DAY)); }
function renderCumulative(){
  var series=[],k;
  for(k=0;k<4;k++){
    var y=String(+selYear-k);
    if(k===0||ofYear(y).length){ var c=cumulative(y); c.col="var(--s"+(k+1)+")"; series.push(c); }
  }
  var goal=goalFor(selYear), box=$("cum"), W=Math.max(280,box.clientWidth), H=260, L=44, R=44, T=12, B=22;
  var max=goal; series.forEach(function(c){ max=Math.max(max,c.v[c.end]); });
  max=max||1;
  var st=niceStep(max), top=Math.ceil(max/st)*st;
  function X(i){ return L+i/365*(W-L-R); }
  function Y(v){ return H-B-v/top*(H-T-B); }
  var s="",v,i;
  for(v=0;v<=top+st/2;v+=st)
    s+='<line x1="'+L+'" x2="'+(W-R)+'" y1="'+Y(v)+'" y2="'+Y(v)+'" stroke="var(--border)"/>'+
       '<text x="'+(L-6)+'" y="'+(Y(v)+3)+'" text-anchor="end" font-size="10" fill="var(--text-3)">'+(st<1?v.toFixed(1):sep(Math.round(v)))+'</text>';
  for(i=0;i<12;i+=(W<520?2:1))
    s+='<text x="'+X((Date.UTC(2024,i,1)-Date.UTC(2024,0,1))/DAY)+'" y="'+(H-6)+'" font-size="10" fill="var(--text-3)">'+MON[i]+'</text>';
  if(goal) s+='<line id="goalLine" x1="'+X(0)+'" y1="'+Y(0)+'" x2="'+X(365)+'" y2="'+Y(goal)+'" stroke="var(--text-3)" stroke-width="1.5" stroke-dasharray="5 4"/>';
  series.slice().reverse().forEach(function(c){
    var pts=[]; for(var j=0;j<=c.end;j++) pts.push(X(j).toFixed(1)+","+Y(c.v[j]).toFixed(1));
    s+='<polyline class="cum-line" data-year="'+c.y+'" points="'+pts.join(" ")+'" fill="none" stroke="'+c.col+'" stroke-width="'+(c.y===selYear?3:2)+'" stroke-linejoin="round" stroke-linecap="round"/>';
  });
  // Year labels at the line ends, pushed apart when lines finish close together.
  var last=-99;
  series.map(function(c){ return {c:c,x:X(c.end),y:Y(c.v[c.end])}; }).sort(function(a,b){return a.y-b.y;}).forEach(function(p){
    var ly=Math.max(p.y,last+12); last=ly;
    s+='<circle cx="'+p.x+'" cy="'+p.y+'" r="4" fill="'+p.c.col+'" stroke="var(--surface)" stroke-width="2"/>'+
       '<text x="'+(p.x+8)+'" y="'+(ly+4)+'" font-size="11" fill="var(--text-2)"'+(p.c.y===selYear?' font-weight="700"':'')+'>'+p.c.y+'</text>';
  });
  s+='<line id="cumX" y1="'+T+'" y2="'+(H-B)+'" stroke="var(--text-3)" style="display:none"/>'+
     '<rect id="cumHit" x="'+L+'" y="0" width="'+(W-L-R)+'" height="'+H+'" fill="transparent"/>';
  box.innerHTML='<svg width="'+W+'" height="'+H+'" role="img" aria-label="Cumulative distance in '+esc(selYear)+' compared with previous years">'+s+'</svg>';
  function hover(e){
    var r=$("cumHit").getBoundingClientRect();
    var j=Math.max(0,Math.min(365,Math.round((e.clientX-r.left)/r.width*365))), x=$("cumX");
    x.setAttribute("x1",X(j)); x.setAttribute("x2",X(j)); x.style.display="";
    showTip(e,slotLabel(j)+"\n"+series.filter(function(c){return j<=c.end;}).map(function(c){
      return c.y+": "+fmtKm(c.v[j])+" km";
    }).concat(goal?["Goal pace: "+fmtKm(goal*j/365)+" km"]:[]).join("\n"));
  }
  function leave(){ hideTip(); $("cumX").style.display="none"; }
  $("cumHit").addEventListener("mousemove",hover);
  $("cumHit").addEventListener("mouseleave",leave);
  $("cumHit").addEventListener("touchstart",function(e){ hover(e.touches[0]); setTimeout(leave,3000); },{passive:true});
  $("cumLegend").innerHTML=series.map(function(c){
    return '<span><i style="background:'+c.col+'"></i>'+c.y+'</span>';
  }).join("")+(goal?'<span><i class="goal"></i>Goal '+fmtInt(goal)+' km</span>':'');
  $("cumTable").innerHTML='<table><thead><tr><th>End of</th>'+series.map(function(c){return '<th>'+c.y+'</th>';}).join("")+
    '</tr></thead><tbody>'+MON.map(function(m,mi){
      var e=(Date.UTC(2024,mi+1,1)-Date.UTC(2024,0,1))/DAY-1, b=(Date.UTC(2024,mi,1)-Date.UTC(2024,0,1))/DAY;
      return '<tr><td>'+m+'</td>'+series.map(function(c){
        return '<td class="num">'+(b>c.end?'—':fmtKm(c.v[Math.min(e,c.end)])+' km')+'</td>';
      }).join("")+'</tr>';
    }).join("")+'</tbody></table>';
}

// ---- highlights, milestones, weather, bikes ---------------------------------
function rec(label,val,sub,link){
  return '<div class="rec"><div class="rl">'+esc(label)+'</div><div class="rv">'+esc(val)+'</div><div class="rs">'+esc(sub)+'</div>'+
    (link?'<div style="font-size:.73rem;margin-top:.3rem">'+link+'</div>':'')+'</div>';
}
function actLink(a){ return '<a href="activity.html?id='+encodeURIComponent(a.id)+'">View activity →</a>'; }
function monthLink(ds){ return '<a href="index.html" data-month="'+(+ds.slice(5,7))+'" data-year="'+ds.slice(0,4)+'">View activities →</a>'; }
function actRec(label,b,fmt){
  return b?rec(label,fmt(b.v),fmtDay(b.a.date)+" · "+fmtKm(km(b.a))+" km\n"+(b.a.name||""),actLink(b.a)):"";
}
function topBucket(acts,keyFn){
  var m={},top=null;
  acts.forEach(function(a){ var k=keyFn(a); m[k]=(m[k]||0)+km(a); });
  Object.keys(m).sort().forEach(function(k){ if(m[k]>0&&(!top||m[k]>top.v)) top={k:k,v:m[k]}; });
  return top;
}
function longestStreak(acts){
  var seen={},top=null,cur=null;
  acts.forEach(function(a){ seen[a.date]=1; });
  Object.keys(seen).sort().forEach(function(d){
    cur=cur&&utc(d)-utc(cur.to)===DAY?{n:cur.n+1,from:cur.from,to:d}:{n:1,from:d,to:d};
    if(!top||cur.n>top.n) top=cur;
  });
  return top;
}
function positive(fn){ return function(a){ var v=fn(a); return v>0?v:null; }; }
function renderHighlights(acts){
  var h=actRec("Longest distance",best(acts,positive(km)),function(v){return fmtKm(v)+" km";})+
    actRec("Longest time",best(acts,positive(function(a){return a.moving_time;})),fmtH)+
    actRec("Fastest avg speed",best(acts,function(a){
      return a.moving_time>0&&km(a)>=minFastKm(a.sport_type)?km(a)/a.moving_time*3600:null;
    }),function(v){return v.toFixed(1)+" km/h";})+
    actRec("Most elevation",best(acts,positive(function(a){return a.total_elevation_gain;})),function(v){return fmtInt(v)+" m";});
  var w=topBucket(acts,function(a){return weekOf(a.date);}), m=topBucket(acts,function(a){return a.date.slice(0,7);}), s=longestStreak(acts);
  if(w) h+=rec("Best week",fmtKm(w.v)+" km",fmtDay(w.k)+" – "+fmtDay(iso(utc(w.k)+6*DAY)));
  if(m) h+=rec("Best month",fmtKm(m.v)+" km",MON_F[+m.k.slice(5,7)-1],monthLink(m.k));
  if(s) h+=rec("Longest streak",s.n+" day"+(s.n===1?"":"s"),s.n===1?fmtDay(s.from):fmtDay(s.from)+" – "+fmtDay(s.to));
  $("highlights").innerHTML=h;
}
function renderMilestones(acts){
  var acc=0,i=0,hit=[];
  acts.slice().sort(function(a,b){ return a.date<b.date?-1:a.date>b.date?1:0; }).forEach(function(a){
    acc+=km(a);
    while(i<MILESTONES.length&&acc>=MILESTONES[i]){ hit.push({km:MILESTONES[i],a:a}); i++; }
  });
  $("mileSec").style.display=acc>0?"":"none";
  $("milestones").innerHTML=hit.slice(-6).map(function(m){
    return rec(fmtInt(m.km)+" km",fmtDay(m.a.date),"day "+((utc(m.a.date)-utc(selYear+"-01-01"))/DAY+1)+" of the year\n"+(m.a.name||""),actLink(m.a));
  }).join("");
  $("nextMile").innerHTML=selYear===today().slice(0,4)&&i<MILESTONES.length
    ?"Next: <b>"+fmtInt(MILESTONES[i])+" km</b> — "+fmtKm(MILESTONES[i]-acc)+" km to go.":"";
}
function num(v){ return v!=null&&isFinite(Number(v))?Number(v):null; }
function renderWeather(acts){
  var deg=function(v){ return Math.round(v)+" °C"; };
  var h=actRec("Coldest",best(acts,function(a){ var t=num(a.average_temp); return t===null?null:-t; }),function(v){return deg(-v+0);})+
    actRec("Hottest",best(acts,function(a){ return num(a.average_temp); }),deg);
  var known=acts.filter(function(a){ return num(a.precipitation)!==null; });
  if(known.length){
    var wet=known.filter(function(a){ return num(a.precipitation)>=1; });
    h+=rec("Rainy days out",wet.length+" activit"+(wet.length===1?"y":"ies"),"on days with at least 1 mm of rain\n"+Math.round(wet.length/known.length*100)+"% of activities with rain data");
    h+=actRec("Wettest day out",best(wet,function(a){ return num(a.precipitation); }),function(v){return v.toFixed(1)+" mm";});
  }
  $("wxSec").style.display=h?"":"none";
  $("weather").innerHTML=h;
}
// Manual assignment first, then the Strava/HealthSync gear, then the default bike.
function bikeOf(a){
  var g=ASSIGNS[a.id]||a.gear_id, i;
  for(i=0;i<BIKES.length;i++) if(g?(BIKES[i].gearId===g||BIKES[i].name===g):BIKES[i].isDefault) return BIKES[i].name;
  return g?((DATA.gears||{})[g]||{}).name||g:"No bike assigned";
}
function renderBikes(acts){
  var m={},tot=0;
  acts.forEach(function(a){
    if(!isRide(a.sport_type)||!(km(a)>0)) return;
    var n=bikeOf(a), b=m[n]||(m[n]={n:n,km:0,c:0});
    b.km+=km(a); b.c++; tot+=km(a);
  });
  var l=Object.keys(m).map(function(k){return m[k];}).sort(function(a,b){return b.km-a.km;});
  $("bikeSec").style.display=l.length?"":"none";
  $("bikes").innerHTML=l.map(function(b){
    return '<div class="bikebar"><span>'+esc(b.n)+'</span><div class="trk"><div class="fil" style="width:'+(b.km/l[0].km*100).toFixed(1)+'%"></div></div>'+
      '<span>'+fmtKm(b.km)+' km · '+Math.round(b.km/tot*100)+'% · '+b.c+' ride'+(b.c===1?'':'s')+'</span></div>';
  }).join("");
}

// ---- render -----------------------------------------------------------------
function render(){
  var acts=ofYear(selYear), none=!acts.length;
  hideTip();
  $("review").style.display=none?"none":"";
  $("empty").style.display=none?"":"none";
  $("empty").textContent="No "+(selSport==="All"?"":selSport+" ")+"activities in "+selYear+".";
  $("meta").textContent=selYear+" · "+(selSport==="All"?"all sports":selSport)+" · "+acts.length+" activit"+(acts.length===1?"y":"ies");
  if(none) return;
  renderNumbers(acts); renderCalendar(acts); renderCumulative(); renderHighlights(acts);
  renderMilestones(acts); renderWeather(acts); renderBikes(acts);
}
function fillSelect(id,opts,val){
  $(id).innerHTML=opts.map(function(o){ return '<option value="'+esc(o[0])+'">'+esc(o[1])+'</option>'; }).join("");
  $(id).value=val;
}
function getJson(url,fallback){
  return fetch(url,{cache:"no-store"}).then(function(r){ return r.ok?r.json():fallback; }).catch(function(){ return fallback; });
}
function load(keep){
  if(!keep) progressStart();
  return Promise.all([
    fetch("activities.json",{cache:"no-cache"}).then(function(r){ if(!r.ok) throw new Error("HTTP "+r.status); return r.json(); }),
    getJson("/cgi-bin/ride-goals",{}), getJson("/cgi-bin/bike-service",{}), getJson("/cgi-bin/bike-assign",{})
  ]).then(function(d){
    DATA=d[0]; ACTS=DATA.activities||[];
    GOALS=(d[1]&&d[1].goals)||{}; BIKES=(d[2]&&Array.isArray(d[2].bikes))?d[2].bikes:[]; ASSIGNS=d[3]||{};
    var ys={},sp={},saved=null;
    ACTS.forEach(function(a){ if(a.date) ys[a.date.slice(0,4)]=1; var s=a.sport_type||""; if(s) sp[s]=(sp[s]||0)+km(a); });
    var years=Object.keys(ys).sort().reverse(), sports=Object.keys(sp).sort(function(a,b){return sp[b]-sp[a];});
    if(!years.length) years=[today().slice(0,4)];
    try{ saved=JSON.parse(sessionStorage.getItem(KEY)); }catch(e){}
    saved=saved||{};
    // Newest year with data: on 1 January this still opens on the year just finished.
    selYear=years.indexOf(saved.year)>=0?saved.year:years[0];
    selSport=saved.sport==="All"||sports.indexOf(saved.sport)>=0?saved.sport:sports.indexOf("Ride")>=0?"Ride":"All";
    fillSelect("yearSel",years.map(function(y){return [y,y];}),selYear);
    fillSelect("sportSel",[["All","All sports"]].concat(sports.map(function(s){return [s,s];})),selSport);
    progressDone();
    render();
  }).catch(function(e){
    progressDone();
    $("meta").textContent="Error loading activities.json: "+e.message;
    $("review").style.display="none";
  });
}
function changed(){
  selYear=$("yearSel").value; selSport=$("sportSel").value;
  try{ sessionStorage.setItem(KEY,JSON.stringify({year:selYear,sport:selSport})); }catch(e){}
  render();
}
$("yearSel").addEventListener("change",changed);
$("sportSel").addEventListener("change",changed);
// "View activities" opens the dashboard filtered to that month.
$("highlights").addEventListener("click",function(e){
  var a=e.target.closest&&e.target.closest("a[data-month]");
  if(!a) return;
  try{ sessionStorage.setItem("activityFilter",JSON.stringify({year:a.getAttribute("data-year"),month:a.getAttribute("data-month"),sport:selSport==="All"?"all":selSport})); }catch(err){}
});
var _rs=null,_rw=window.innerWidth;
window.addEventListener("resize",function(){
  if(window.innerWidth===_rw) return;
  _rw=window.innerWidth; clearTimeout(_rs);
  _rs=setTimeout(function(){ if(DATA) render(); },150);
});
load();
// Called by offline.js when a sync rewrote activities.json.
window.onDataChanged=function(){ return load(true); };
(function(){
  var root=document.documentElement;
  var btn=document.getElementById('theme-tog');
  function isDark(){return root.dataset.theme==='dark'||(!root.dataset.theme&&matchMedia('(prefers-color-scheme:dark)').matches);}
  function syncBtn(){btn.textContent=isDark()?'☀️':'🌙';}
  syncBtn();
  btn.onclick=function(){root.dataset.theme=isDark()?'light':'dark';localStorage.setItem('theme',root.dataset.theme);syncBtn();};
  matchMedia('(prefers-color-scheme:dark)').addEventListener('change',syncBtn);
})();
</script>
<div class="meta" style="text-align:center;padding:.5rem 0 1rem"><a href="https://github.com/raczeja/StatsServiceBook" target="_blank" rel="noopener">StatsServiceBook on GitHub</a></div>
</body>
</html>
HTML

log "wrote $WEB_DIR/year.html"
