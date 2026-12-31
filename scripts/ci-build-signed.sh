#!/usr/bin/env bash

set -e

echo "=== STEP: Create Capacitor project ==="

set -e
cat > package.json <<'JSON'
{"private":true,"scripts":{"build":"node scripts/prepare-web.mjs && node scripts/bundle-native.mjs"},"dependencies":{"@capacitor/android":"8.5.1","@capacitor/cli":"8.5.1","@capacitor/core":"8.5.1","esbuild":"0.25.9","typescript":"5.9.2"}}
JSON
cat > capacitor.config.ts <<'EOF2'
import type { CapacitorConfig } from '@capacitor/cli';
const config: CapacitorConfig={appId:'com.woorijip.family',appName:'완후율',webDir:'www',android:{useLegacyBridge:false,adjustMarginsForEdgeToEdge:'disable'},server:{androidScheme:'https'}};
export default config;
EOF2
mkdir -p scripts native
cat > native/native-bridge.js <<'EOF2'
(()=>{
  let tokenLast='';
  const native=()=>window.WoorijipNative&&typeof window.WoorijipNative.startNativeLocation==='function';
  const me=()=>{try{return(typeof currentUser!=='undefined'&&currentUser)||localStorage.getItem('woorijipMyName')||''}catch(e){return''}};
  const locOn=()=>{try{
    if(localStorage.getItem('woorijipLocationSharing')==='1'||localStorage.getItem('woorijipLocationSharingEnabled')==='1')return true;
    const u=me();
    if(u&&typeof locationSharingSettings!=='undefined'&&locationSharingSettings&&Object.prototype.hasOwnProperty.call(locationSharingSettings,u)) return locationSharingSettings[u]===true;
    const raw=localStorage.getItem('woorijipLocationSharingSettings');
    if(u&&raw){const m=JSON.parse(raw);if(Object.prototype.hasOwnProperty.call(m,u))return m[u]===true;}
    return false;
  }catch(e){return false}};
  async function ensureAuth(){
    try{
      if(typeof sb==='undefined'||!sb.auth)return false;
      const s=await sb.auth.getSession();
      if(s.data?.session)return true;
      const r=await sb.auth.signInAnonymously();
      if(r.error){console.warn('[v25] anonymous auth:',r.error.message);return false;}
      return !!r.data?.session;
    }catch(e){console.warn('[v25] auth:',e);return false}
  }
  async function syncToken(){
    try{
      const user=me(), token=window.WoorijipNative?.getFcmToken?.()||'';
      if(!user||!token||typeof sb==='undefined')return;
      if(token===tokenLast)return;
      if(!(await ensureAuth()))return;
      const {error}=await sb.from('family_fcm_tokens').upsert({user_name:user,token,updated_at:new Date().toISOString()},{onConflict:'user_name'});
      if(error)console.warn('[v25] FCM token sync:',error.message);
      else{tokenLast=token;console.log('[v25] FCM token synced:',user);tokenLast=token}
    }catch(e){console.warn('[v25] token sync exception:',e)}
  }
  function keep(){
    if(!native())return;
    const u=me();if(!u)return;
    try{
      WoorijipNative.setLocationUser(u);
      if(locOn()) WoorijipNative.startNativeLocation();
      else WoorijipNative.stopNativeLocation();
    }catch(e){console.warn('[v25] GPS bridge',e)}
  }
  function pendingPush(){
    try{
      const raw=window.WoorijipNative?.getPendingPush?.();if(!raw)return;
      const d=JSON.parse(raw);window.WoorijipNative?.clearPendingPush?.();
      const age=d.sentTime?(Date.now()-Number(d.sentTime)):0;
      if(d.type==='video'&&d.from&&d.sentTime&&age>45000){
        try{window.WoorijipNative?.cancelVideoCallNotification?.();}catch(e){}
        console.log('[v62] stale video push ignored, age(ms)=',age);
        return;
      }
      const go=()=>{
        if(d.type==='video'&&d.from&&typeof window.verifyAndShowIncomingVideo==='function'){
          /* v62: 앱이 꺼진 사이 발신자가 취소했을 수 있으므로, 발신자에게 아직 통화 중인지 확인한 뒤에만 받기/거절 창을 연다. */
          window.verifyAndShowIncomingVideo(d);console.log('[v62] verify incoming video from',d.from);
          return true;
        }
        if(d.type==='dm'&&d.from&&typeof window.goToPage==='function'){
          /* v76: 1:1 메시지 알림은 가족톡이 아니라 해당 가족과의 1:1 채팅방으로 연다. 앱 데이터가 아직 준비 전이면 최대 ~10초간 재시도. */
          const openDmFrom=(n)=>{
            try{
              const ready=typeof family!=='undefined'&&Array.isArray(family)&&typeof currentUser!=='undefined'&&!!currentUser&&typeof openPersonSheet==='function'&&typeof openDm==='function';
              if(ready){
                const idx=family.indexOf(d.from);
                if(idx>=0&&d.from!==currentUser){activePersonIndex=idx;openPersonSheet(idx);setTimeout(()=>{try{openDm()}catch(e){window.goToPage('chat')}},120);return;}
                window.goToPage('chat');return;
              }
            }catch(e){console.warn('[v76] open dm',e)}
            if(n<15)setTimeout(()=>openDmFrom(n+1),700);
          };
          openDmFrom(0);
          return true;
        }
        if((d.type==='group'||d.type==='chat')&&typeof window.goToPage==='function'){window.goToPage('chat');return true}
        return false;
      };
      if(!go())setTimeout(()=>{if(!go())setTimeout(go,1500)},800);
    }catch(e){console.warn('[v25] pending push',e)}
  }
  /* v30: 영상통화 수신은 인증/FCM 토큰 동기화를 기다리지 않는다. */
  function fastPending(){try{pendingPush();}catch(e){console.warn('[v30] pending push:',e)}}
  fastPending();
  document.addEventListener('DOMContentLoaded',fastPending,{once:true});
  window.addEventListener('load',fastPending,{once:true});
  const fastTimer=setInterval(fastPending,500);
  setTimeout(()=>clearInterval(fastTimer),20000);
  async function boot(){fastPending();await ensureAuth();await syncToken();keep();setTimeout(keep,1500);setTimeout(keep,5000);fastPending();}
  setTimeout(boot,300);
  setInterval(()=>{syncToken();keep();fastPending();},3000);
})();
EOF2
cat > scripts/prepare-web.mjs <<'EOF2'
import fs from 'node:fs';
import path from 'node:path';
const root=process.cwd();
const out=path.join(root,'www');
const excluded=new Set(['.git','.github','android','www','node_modules','native','scripts','package.json','package-lock.json','capacitor.config.ts']);
fs.rmSync(out,{recursive:true,force:true});
fs.mkdirSync(out,{recursive:true});
for(const name of fs.readdirSync(root)){
  if(excluded.has(name)) continue;
  fs.cpSync(path.join(root,name),path.join(out,name),{recursive:true});
}
/* v80: 시간대별 아이콘 원본 PNG(launcher-icons)는 APK 리소스로만 쓰고 웹 자산(www)에는 넣지 않는다. */
fs.rmSync(path.join(out,'assets','launcher-icons'),{recursive:true,force:true});
const htmlPath=path.join(out,'index.html');
let html=fs.readFileSync(htmlPath,'utf8');
/* v55: patch the ORIGINAL app functions in the generated HTML.
   Global window wrappers were not reliably replacing the original global function bindings. */
const v55PhotoPatch=`async function changeProfilePhoto(i,file){
  if(currentUser!==ADMIN_NAME){alert('관리자(아빠)만 프로필 사진을 변경할 수 있어요.');return;}
  if(!file)return;
  if(!file.type.startsWith('image/')){alert('이미지 파일만 선택할 수 있어요.');return;}
  try{
    const reader=new FileReader();
    const dataUrl=await new Promise((resolve,reject)=>{reader.onerror=()=>reject(reader.error||new Error('파일 읽기 실패'));reader.onload=()=>resolve(reader.result);reader.readAsDataURL(file);});
    profilePhotos[i]=dataUrl;
    localStorage.setItem('woorijipProfilePhotos',JSON.stringify(profilePhotos));
    renderFamily();renderBackgroundFamily();renderBackgroundDashboard();checkAdminPermissions();
    showToast(family[i]+'님의 프로필 사진을 공용 DB에 저장하고 있어요...');
    const row={member_name:family[i],photo_data:dataUrl,updated_by:currentUser,updated_at:new Date().toISOString()};
    const saved=await sb.from('family_profile_photos').upsert(row,{onConflict:'member_name'});
    if(saved.error)throw saved.error;
    const verify=await sb.from('family_profile_photos').select('member_name,photo_data,updated_at').eq('member_name',family[i]).maybeSingle();
    if(verify.error)throw verify.error;
    if(!verify.data?.photo_data)throw new Error('공용 프로필 사진 저장값을 확인하지 못했습니다.');
    profilePhotos[i]=verify.data.photo_data;
    localStorage.setItem('woorijipProfilePhotos',JSON.stringify(profilePhotos));
    renderFamily();renderBackgroundFamily();renderBackgroundDashboard();
    showToast(family[i]+'님의 프로필 사진을 가족 전체에 공유했어요.');
  }catch(e){console.error('[v55] profile photo save failed',e);alert('프로필 사진 공용 저장 실패: '+(e?.message||e));}
}
`;
html=html.replace(/function changeProfilePhoto\(i,file\)\{[\s\S]*?\n\}\n\nfunction deleteFamilyMember/,v55PhotoPatch+'\nfunction deleteFamilyMember');

/* v55: direct patch of original caller. No sendVideoSignal wrapper/delay. */
html=html.replace(
  "sendVideoSignal({type:'invite',from:currentUser,to:name});",
  "try{ const started=Date.now(); const result=await sb.functions.invoke('send-push',{body:{record:{sender_name:currentUser,receiver_name:name,content:'영상통화'},type:'video'}}); console.log('[v59] VIDEO PUSH RESULT',JSON.stringify(result.data||null),result.error||null,'ms=',Date.now()-started); }catch(e){ console.warn('[v59] video push invoke',e); }\n    sendVideoSignal({type:'invite',from:currentUser,to:name});\n    clearTimeout(window.__vvCallerTimer); window.__vvCallerTimer=setTimeout(()=>{ try{ if(videoCallRole==='caller' && !window.__vvAccepted && videoTargetUser===name){ endVideoCall(); showToast('상대방이 응답하지 않아 통화를 종료했어요.'); } }catch(e){ console.warn('[v65] caller timeout',e); } },45000);"
);
/* v44: 현재 원본 initVideoCalling은 SUBSCRIBED 상태를 videoChannel.__ready에 기록하지 않아
   v30 accept 래퍼가 영원히 대기하는 문제를 수정한다. */
html=html.replace(
  "if(status!=='SUBSCRIBED') console.warn('영상통화 채널 연결 상태:',status);",
  "if(status==='SUBSCRIBED'){videoChannel.__ready=true;console.log('[v44] video channel SUBSCRIBED');}else{videoChannel.__ready=false;console.warn('영상통화 채널 연결 상태:',status);}"
);
          /* v26: Perplexity Web Push(VAPID) app.js는 Android FCM과 중복/충돌하므로 APK에서는 제외 */
html=html.replace(/\s*<script[^>]+src=[\"'](?:\.\/)?app\.js[\"'][^>]*><\/script>\s*/gi,'\n');
try{ fs.rmSync(path.join(out,'app.js'),{force:true}); }catch{}
/* v62: 발신자 취소 인식.
   (1) 발신자가 통화 시작 전에 끊으면 푸시로도 취소를 알린다(send-push 가 'video_cancel' 을 지원해야 즉시 벨이 꺼진다).
   (2) 수신자가 앱을 켰을 때, 푸시로 받은 통화는 발신자에게 'poll' 로 아직 통화 중인지 물어보고 'ringing' 응답이 있을 때만 받기/거절 창을 연다. */
html=html.replace("function endVideoCall(){\n","function endVideoCall(){\n  if(videoCallRole==='caller' && !window.__vvAccepted && videoTargetUser){ try{ const __to=videoTargetUser; sb.functions.invoke('send-push',{body:{record:{sender_name:currentUser,receiver_name:__to,content:'영상통화 취소'},type:'video_cancel'}}).then(r=>console.log('[v62] cancel push',JSON.stringify(r.data||null),r.error||null)).catch(e=>console.warn('[v62] cancel push',e)); }catch(e){console.warn('[v62] cancel push',e);} }\n");
html=html.replace("function cleanupVideoCall(message){\n","function cleanupVideoCall(message){\n  clearTimeout(window.__vvCallerTimer); window.__vvAccepted=false;\n");
html=html.replace("    if(payload.type==='accept'){\n      if(videoTargetUser!==payload.from) return;\n","    if(payload.type==='accept'){\n      if(videoTargetUser!==payload.from) return;\n      window.__vvAccepted=true;\n");
html=html.replace("    if(payload.type==='invite'){\n","    if(payload.type==='poll'){\n      if(videoCallRole==='caller' && videoPeer && !window.__vvAccepted && videoTargetUser===payload.from){ sendVideoSignal({type:'ringing',from:currentUser,to:payload.from}); }\n      return;\n    }\n    if(payload.type==='ringing'){ try{window.__vvRinging&&window.__vvRinging(payload.from);}catch(e){} return; }\n    if(payload.type==='invite'){\n");
html=html.replace("setTimeout(()=>{ showIncomingVideoCall && showIncomingVideoCall(data.from); }, 800);","setTimeout(()=>{ if(window.verifyAndShowIncomingVideo) window.verifyAndShowIncomingVideo(data); else if(typeof showIncomingVideoCall==='function') showIncomingVideoCall(data.from); }, 800);");
const css=`
<style id="woorijip-v25-fixes">
/* v25-systembar-fix: Android 상태표시줄과 앱 콘텐츠 겹침 방지 */
html,body{padding-top:0!important;margin-top:0!important;box-sizing:border-box}
/* v60: 채팅창 높이/입력창 위치는 index.html의 chat-fit-v60 스크립트가 실측으로 맞춘다. */
/* v20: 뭐할까 페이지가 하단 네비에 가려지지 않도록 충분한 하단 여백 */
#schedule{padding-bottom:calc(190px + var(--sab))!important;min-height:calc(100dvh - 100px);box-sizing:border-box}
#schedule .card:last-child{margin-bottom:70px!important}
@media(max-width:720px){#schedule{padding-bottom:calc(210px + var(--sab))!important}}
#schedule .card:last-child{margin-bottom:40px}
</style>`;
const js=`
<script id="woorijip-v25-fixes-js">
/* v69: 가족 이름/전화번호 입력창이 위치/상태 갱신으로 재렌더링될 때
   입력값과 키보드 포커스가 사라지는 문제를 방지한다.
   원본 renderFamily()는 familyPhones 기준으로 입력창을 다시 만들기 때문에,
   사용자가 아직 저장 버튼을 누르기 전에 값이 덮어써질 수 있었다. */
(function installV69FamilyEditorGuard(){
  try{
    if(window.__v69FamilyEditorGuard)return;
    if(typeof window.renderFamily!=='function')return;
    const originalRenderFamily=window.renderFamily;
    const snapshot=()=>{
      const out={};
      try{
        document.querySelectorAll('input[id^="name"],input[id^="phone"]').forEach(el=>{
          if(el.id)out[el.id]=el.value;
        });
      }catch(e){}
      return out;
    };
    const active=()=>{
      const el=document.activeElement;
      return el && (el.id||'');
    };
    window.renderFamily=function(){
      const values=snapshot();
      const focused=active();
      let focusedType='';
      try{focusedType=document.activeElement?.type||'';}catch(e){}
      const r=originalRenderFamily.apply(this,arguments);
      try{
        Object.keys(values).forEach(id=>{
          const el=document.getElementById(id);
          if(el && values[id]!==undefined)el.value=values[id];
        });
        if(focused){
          const el=document.getElementById(focused);
          if(el){
            try{el.focus({preventScroll:true});}catch(e){el.focus();}
            if(typeof el.setSelectionRange==='function' && (focusedType==='tel'||focusedType==='text')){
              const p=el.value.length;
              try{el.setSelectionRange(p,p);}catch(e){}
            }
          }
        }
      }catch(e){console.warn('[v69] family editor restore',e);}
      return r;
    };
    window.__v69FamilyEditorGuard=true;
    console.log('[v69] family editor guard installed');
  }catch(e){console.warn('[v69] family editor guard install',e);}
})();

/* v69: 네이티브 위치 서비스가 권한 승인/가족 설정 로딩보다 먼저
   시작되어 종료된 경우, 설정이 로드된 뒤 다시 시작한다. */
(function installV69NativeLocationRetry(){
  try{
    const retry=()=>{
      try{
        if(!(window.Capacitor?.isNativePlatform?.() || window.WoorijipNative?.startNativeLocation))return;
        const u=(typeof currentUser!=='undefined'&&currentUser)||localStorage.getItem('woorijipMyName')||'';
        if(!u)return;
        let enabled=localStorage.getItem('woorijipLocationSharing')==='1';
        if(!enabled && typeof locationSharingSettings!=='undefined' && locationSharingSettings && Object.prototype.hasOwnProperty.call(locationSharingSettings,u)){
          enabled=locationSharingSettings[u]===true;
        }
        if(!enabled){
          try{
            const raw=localStorage.getItem('woorijipLocationSharingSettings');
            if(raw){const m=JSON.parse(raw);if(Object.prototype.hasOwnProperty.call(m,u))enabled=m[u]===true;}
          }catch(e){}
        }
        if(enabled && window.WoorijipNative){
          window.WoorijipNative.setLocationUser(u);
          window.WoorijipNative.startNativeLocation();
          localStorage.setItem('woorijipLocationSharing','1');
          console.log('[v69] native location retry started',u);
        }
      }catch(e){console.warn('[v69] native location retry',e);}
    };
    window.addEventListener('focus',()=>setTimeout(retry,300));
    document.addEventListener('visibilitychange',()=>{if(!document.hidden)setTimeout(retry,300);});
    setTimeout(retry,1800);
    setTimeout(retry,5000);
  }catch(e){}
})();


(function(){
  const log=(...a)=>console.log('[v25]',...a);
  const warn=(...a)=>console.warn('[v25]',...a);
  const me=()=>{try{return(typeof currentUser!=='undefined'&&currentUser)||localStorage.getItem('woorijipMyName')||''}catch(e){return''}};
  async function ensureAuth(){
    try{
      if(typeof sb==='undefined'||!sb.auth)return false;
      const s=await sb.auth.getSession();
      if(s.data?.session)return true;
      const r=await sb.auth.signInAnonymously();
      if(r.error){warn('anonymous auth:',r.error.message);return false;}
      return !!r.data?.session;
    }catch(e){warn('auth:',e);return false}
  }
  async function push(record,type){
    try{
      if(typeof sb==='undefined'){warn('push: sb unavailable',type);return false}
      if(!(await ensureAuth())){warn('push: auth unavailable',type);return false}
      log('send-push start',type,record);
      const r=await sb.functions.invoke('send-push',{body:{record,type}});
      if(r.error){warn('send-push error',type,r.error.message||r.error);return false}
      log('send-push result',type,r.data);
      if(r.data && typeof r.data.sent==='number') return r.data.sent>0;
      return true;
    }catch(e){warn('send-push exception',type,e);return false}
  }
  function getDmTarget(){return (typeof family!=='undefined'&&typeof activePersonIndex!=='undefined'&&activePersonIndex!==null)?family[activePersonIndex]:''}

  async function confirmSaved(table, record, started){
    for(let attempt=0;attempt<4;attempt++){
      try{
        const cutoff=new Date(started-15000).toISOString();
        let q=sb.from(table).select('id,created_at').eq('sender_name',record.sender_name).eq('content',record.content).gte('created_at',cutoff).order('created_at',{ascending:false}).limit(1);
        if(table==='direct_messages') q=q.eq('receiver_name',record.receiver_name);
        const {data,error}=await q;
        if(!error&&data?.length)return true;
      }catch(e){warn('confirmSaved',e)}
      await new Promise(r=>setTimeout(r,500));
    }
    return false;
  }
  async function pushAfterSave(table,record,type,started){
    if(!await ensureAuth())return;
    const ok=await confirmSaved(table,record,started);
    if(!ok){warn('DB save not confirmed; push skipped',type,record);return;}
    await push(record,type);
  }
  /* v27: 텍스트 채팅 푸시는 Supabase DB trigger가 담당한다.
     클라이언트 wrapper는 중복 발송/실패 원인이 될 수 있어 제거한다. */
  function wrapDm(){}
  function wrapGroup(){}
  /* 사진 push */
  function wrapPhoto(){
    if(typeof window.uploadChatPhoto!=='function')return;
    if(window.uploadChatPhoto.__v25Push)return;
    const original=window.uploadChatPhoto;
    window.uploadChatPhoto=async function(file,type){
      const target=type==='dm'?getDmTarget():'';
      const result=await original.apply(this,arguments);
      if(file&&me()){
        const isVid=(typeof isChatVideoFile==='function'&&isChatVideoFile(file))||(file&&String(file.type||'').indexOf('video/')===0);
        const rec=type==='dm'?{sender_name:me(),receiver_name:target,content:isVid?'🎬 동영상을 보냈습니다.':'📷 사진을 보냈습니다.'}:{sender_name:me(),content:isVid?'🎬 동영상을 보냈습니다.':'📷 사진을 보냈습니다.'};
        await push(rec,type==='dm'?'dm':'group');
      }
      return result;
    };
    window.uploadChatPhoto.__v25Push=true;
    log('photo wrapper installed');
  }

  function wrapIncomingVideo(){
    if(typeof window.showIncomingVideoCall!=='function'||window.showIncomingVideoCall.__v26State)return;
    const original=window.showIncomingVideoCall;
    window.showIncomingVideoCall=function(name){
      try{
        if(typeof videoIncomingFrom!=='undefined')videoIncomingFrom=name;
        if(typeof videoTargetUser!=='undefined')videoTargetUser=name;
        if(typeof videoCallRole!=='undefined')videoCallRole='callee';
      }catch(e){warn('incoming video state',e)}
      return original.apply(this,arguments);
    };
    window.showIncomingVideoCall.__v26State=true;
    log('showIncomingVideoCall v26 state wrapper installed');
  }
  /* v30: 기존에 검증된 영상통화 signaling은 그대로 사용한다.
     v27~v29의 sendVideoSignal 교체가 연결을 깨뜨릴 수 있어 원본을 보존한다.
     단, accept 직전에 원본 Realtime 채널이 SUBSCRIBED인지 기다린다. */
  async function ensureOriginalVideoChannel(){
    try{
      for(let attempt=0;attempt<3;attempt++){
        try{if(typeof videoChannel!=='undefined'&&videoChannel?.__ready)return true;}catch(e){}
        /* 첫 구독이 실패/멈춘 경우 기존 채널을 제거하고 다시 연결 */
        try{
          if(typeof videoChannel!=='undefined'&&videoChannel&&typeof sb!=='undefined'&&sb?.removeChannel){
            await sb.removeChannel(videoChannel);
          }
        }catch(e){warn('video channel remove',e)}
        try{videoChannel=null;}catch(e){}
        try{if(typeof initVideoCalling==='function')initVideoCalling();}catch(e){warn('video init retry',e)}
        const end=Date.now()+5000;
        while(Date.now()<end){
          if(typeof videoChannel!=='undefined'&&videoChannel?.__ready)return true;
          await new Promise(r=>setTimeout(r,100));
        }
        warn('video channel retry '+(attempt+1));
      }
    }catch(e){warn('original video channel wait',e)}
    return !!(typeof videoChannel!=='undefined'&&videoChannel?.__ready);
  }
  function wrapVideoSignal(){ return; }
  function installVideoDiagnostics(){
    if(window.__v28VideoDiag)return;window.__v28VideoDiag=true;
    const wrap=(name)=>{
      if(typeof window[name]!=='function'||window[name]['__v28Diag'])return;
      const original=window[name];
      window[name]=function(){
        try{log('VIDEO STEP',name,JSON.stringify(arguments[0]||{}))}catch(e){}
        const r=original.apply(this,arguments);
        try{if(name==='createVideoPeer'&&typeof videoPeer!=='undefined'&&videoPeer){
          videoPeer.addEventListener('icecandidate',e=>{if(e.candidate)log('VIDEO ICE LOCAL',e.candidate.candidate||'candidate');else log('VIDEO ICE LOCAL END');});
          videoPeer.addEventListener('iceconnectionstatechange',()=>log('VIDEO ICE STATE',videoPeer.iceConnectionState));
          videoPeer.addEventListener('connectionstatechange',()=>log('VIDEO PEER STATE',videoPeer.connectionState));
          videoPeer.addEventListener('signalingstatechange',()=>log('VIDEO SIGNAL STATE',videoPeer.signalingState));
          videoPeer.addEventListener('icegatheringstatechange',()=>log('VIDEO ICE GATHER',videoPeer.iceGatheringState));
        }}catch(e){warn('VIDEO peer diagnostics',e)}
        return r;
      };
      window[name]['__v28Diag']=true;
    };
    ['createVideoPeer','createVideoOffer','handleVideoOffer','handleVideoAnswer'].forEach(wrap);
    log('v29 video diagnostics installed');
  }
  function wrapIncomingVideo(){
    if(typeof window.showIncomingVideoCall!=='function'||window.showIncomingVideoCall.__v26State)return;
    const original=window.showIncomingVideoCall;
    window.showIncomingVideoCall=function(name){
      try{
        if(typeof videoIncomingFrom!=='undefined')videoIncomingFrom=name;
        if(typeof videoTargetUser!=='undefined')videoTargetUser=name;
        if(typeof videoCallRole!=='undefined')videoCallRole='callee';
      }catch(e){warn('incoming video state',e)}
      return original.apply(this,arguments);
    };
    window.showIncomingVideoCall.__v26State=true;
    log('showIncomingVideoCall v26 state wrapper installed');
  }
  function wrapVideoStart(){
    /* v54: 원본 startVideoCall은 수정하지 않고 그대로 사용한다. */
    return;
  }
  function wrapVideoAccept(){
    if(typeof window.acceptVideoCall!=='function'||window.acceptVideoCall.__v30Ready)return;
    const original=window.acceptVideoCall;
    window.acceptVideoCall=async function(){
      try{
        const name=(typeof videoIncomingFrom!=='undefined'&&videoIncomingFrom)||document.getElementById('videoIncomingName')?.textContent?.trim()||'';
        if(name){videoIncomingFrom=name;videoTargetUser=name;videoCallRole='callee';}
        const ok=await ensureOriginalVideoChannel();
        if(!ok){setVideoStatus?.('영상통화 서버 연결 실패');return false;}
        log('acceptVideoCall start',name);
        const result=await original.apply(this,arguments);
        log('acceptVideoCall done',name);
        return result;
      }catch(e){warn('acceptVideoCall exception',e);try{setVideoStatus?.('영상통화 연결 오류: '+(e?.message||e));}catch{}return false;}
    };
    window.acceptVideoCall.__v30Ready=true;
    log('acceptVideoCall v30 wrapper installed');
  }

  /* v48: 가족 프로필 사진은 전용 테이블에 한 가족 구성원당 한 행으로 저장 */
  const PROFILE_PHOTO_TABLE='family_profile_photos';
  let profileRealtimeChannel=null;
  const v48FallbackByName={
    '아빠':'./avatar-dad.jpg','엄마':'./avatar-mom.jpg',
    '후야':'./avatar-huya.jpg','니보':'./avatar-nibo.jpg',
    '와니':'./avatar-wani.jpg'
  };
  function v48ValidPhoto(src){
    return typeof src==='string' && (src.startsWith('data:image/') || src.indexOf('http://')===0 || src.indexOf('https://')===0 || src.startsWith('./') || src.startsWith('../'));
  }
  function v48ApplyPhotoRows(rows){
    if(typeof family==='undefined')return;
    const map={};
    (rows||[]).forEach(r=>{if(r?.member_name&&v48ValidPhoto(r.photo_data))map[r.member_name]=r.photo_data;});
    profilePhotos=family.map(name=>map[name]||'');
    localStorage.setItem('woorijipProfilePhotos',JSON.stringify(profilePhotos));
    try{renderFamily();renderBackgroundFamily();renderBackgroundDashboard();}catch(e){}
    repairAvatarImages();
  }
  async function v48LoadProfilePhotos(){
    try{
      const {data,error}=await sb.from(PROFILE_PHOTO_TABLE).select('member_name,photo_data,updated_at');
      if(error)throw error;
      v48ApplyPhotoRows(data||[]);
    }catch(e){warn('v48 profile load',e);repairAvatarImages();}
  }
  async function v48SaveProfilePhoto(name,dataUrl){
    if(currentUser!==ADMIN_NAME){alert('관리자(아빠)만 프로필 사진을 변경할 수 있어요.');return false;}
    try{
      const photoRow={member_name:name,photo_data:dataUrl,updated_by:currentUser,updated_at:new Date().toISOString()};
      const {error}=await sb.from(PROFILE_PHOTO_TABLE).upsert(photoRow,{onConflict:'member_name'});
      if(error)throw error;
      const verify=await sb.from(PROFILE_PHOTO_TABLE).select('member_name,photo_data,updated_at').eq('member_name',name).maybeSingle();
      if(verify.error)throw verify.error;
      if(!verify.data?.photo_data)throw new Error('공용 프로필 사진 DB 저장값이 비어 있습니다.');
      profilePhotos[family.indexOf(name)]=verify.data.photo_data;
      localStorage.setItem('woorijipProfilePhotos',JSON.stringify(profilePhotos));
      renderFamily();renderBackgroundFamily();renderBackgroundDashboard();
      return true;
    }catch(e){
      console.error('[v48] profile photo save failed',e);
      alert('프로필 사진 공용 저장 실패: '+(e?.message||e));
      return false;
    }
  }
  function v48ResizeImage(file){
    return new Promise((resolve,reject)=>{
      const reader=new FileReader();
      reader.onerror=()=>reject(reader.error||new Error('파일 읽기 실패'));
      reader.onload=()=>{
        const src=reader.result;const img=new Image();
        img.onerror=()=>resolve(src);
        img.onload=()=>{
          try{
            const max=640;
            const scale=Math.min(1,max/Math.max(img.naturalWidth||img.width||1,img.naturalHeight||img.height||1));
            const w=Math.max(1,Math.round((img.naturalWidth||img.width)*scale));
            const h=Math.max(1,Math.round((img.naturalHeight||img.height)*scale));
            const c=document.createElement('canvas');c.width=w;c.height=h;
            c.getContext('2d').drawImage(img,0,0,w,h);
            resolve(c.toDataURL('image/jpeg',0.82));
          }catch(e){resolve(src);}
        };
        img.src=src;
      };
      reader.readAsDataURL(file);
    });
  }
  async function v48ChangeProfilePhoto(i,file){
    if(currentUser!==ADMIN_NAME){alert('관리자(아빠)만 프로필 사진을 변경할 수 있어요.');return;}
    if(!file)return;
    if(!file.type.startsWith('image/')){alert('이미지 파일만 선택할 수 있어요.');return;}
    try{
      const name=family[i];
      const dataUrl=await v48ResizeImage(file);
      profilePhotos[i]=dataUrl;
      localStorage.setItem('woorijipProfilePhotos',JSON.stringify(profilePhotos));
      renderFamily();renderBackgroundFamily();renderBackgroundDashboard();checkAdminPermissions();
      showToast(name+'님의 프로필 사진을 저장하고 있어요...');
      const ok=await v48SaveProfilePhoto(name,dataUrl);
      if(ok)showToast(name+'님의 프로필 사진을 가족 전체에 공유했어요.');
    }catch(e){
      console.error('[v48] change profile photo',e);
      alert('프로필 사진 변경 실패: '+(e?.message||e));
    }
  }
  window.changeProfilePhoto=v48ChangeProfilePhoto;
  function initProfilePhotoRealtime(){
    if(profileRealtimeChannel)return;
    profileRealtimeChannel=sb.channel('public:family_profile_photos_v48')
      .on('postgres_changes',{event:'*',schema:'public',table:PROFILE_PHOTO_TABLE},payload=>{
        if(payload.eventType==='DELETE'&&payload.old?.member_name){
          v48LoadProfilePhotos();
        }else if(payload.new?.member_name){
          const idx=family?.indexOf(payload.new.member_name);
          if(idx>=0){profilePhotos[idx]=payload.new.photo_data||'';localStorage.setItem('woorijipProfilePhotos',JSON.stringify(profilePhotos));}
          try{renderFamily();renderBackgroundFamily();renderBackgroundDashboard();}catch(e){}
          repairAvatarImages();
        }
      }).subscribe(status=>log('profile realtime',status));
  }

  function repairAvatarImages(){
    try{
      document.querySelectorAll('img.avatar-img,img.member-avatar-img,img.avatar-img-marker').forEach(img=>{
        const alt=(img.getAttribute('alt')||'').trim();
        const name=alt.replace(/\s*\(.*?\)\s*$/,'').trim();
        const fallback=v44FallbackByName[name];
        const showFallback=()=>{
          if(img.dataset.v44Fallback==='1')return;
          img.dataset.v44Fallback='1';
          img.style.display='block';
          if(fallback)img.src=fallback;
          else{
            const holder=img.parentElement;
            if(holder && !holder.querySelector('.v44-avatar-fallback')){
              const span=document.createElement('span');
              span.className='v44-avatar-fallback';
              span.textContent='👤';
              span.style.cssText='display:grid;place-items:center;width:100%;height:100%;font-size:24px;';
              img.style.display='none';holder.appendChild(span);
            }
          }
        };
        img.onerror=showFallback;
        const src=img.getAttribute('src')||'';
        if(!src || src.startsWith('file:') || src.startsWith('/'))showFallback();
        else if(img.complete && img.naturalWidth===0)showFallback();
      });
    }catch(e){warn('avatar repair',e)}
  }

  function v44RepairInvalidStoredPhotos(){
    try{
      if(!Array.isArray(profilePhotos)||!Array.isArray(family))return;
      let changed=false;
      profilePhotos=family.map((name,i)=>{
        const v=profilePhotos[i];
        if(v && !v44ValidPhoto(v)){changed=true;return '';}
        return v||'';
      });
      if(changed)localStorage.setItem('woorijipProfilePhotos',JSON.stringify(profilePhotos));
    }catch(e){}
  }

  /* v48: 가족 상태도 Realtime으로 즉시 반영 (Supabase publication에 등록) */
  let familyStatusRealtimeChannel=null;
  function initFamilyStatusRealtime(){
    if(familyStatusRealtimeChannel)return;
    familyStatusRealtimeChannel=sb.channel('public:family_status')
      .on('postgres_changes',{event:'*',schema:'public',table:'family_status'},payload=>{
        const row=payload.new;
        if(row?.user_name){
          familyStatusData[row.user_name]=row;
          renderFamilyStatusHome();
          if(typeof renderSheetStatusPicker==='function' && activePersonIndex!==null)renderSheetStatusPicker();
        }else if(payload.eventType==='DELETE' && payload.old?.user_name){
          delete familyStatusData[payload.old.user_name];
          renderFamilyStatusHome();
        }
      }).subscribe();
  }

  async function v44BootSync(){
    try{
      /* v54: Realtime은 보조 경로로 유지하고, 실제 화면 동기화는 주기 조회를 보장한다.
         Realtime 채널 상태가 기기별로 달라도 가족사진/상태가 결국 동일하게 맞춰진다. */
      await v48LoadProfilePhotos();
      initProfilePhotoRealtime();
      initFamilyStatusRealtime();
      if(typeof loadFamilyStatuses==='function')await loadFamilyStatuses();
      const syncAll=async()=>{
        try{await v48LoadProfilePhotos();}catch(e){}
        try{
          if(typeof loadFamilyStatuses==='function'){
            const before=JSON.stringify(familyStatusData||{});
            await loadFamilyStatuses();
            const after=JSON.stringify(familyStatusData||{});
            if(before!==after){
              try{renderFamilyStatusHome();}catch(e){}
              try{if(typeof renderSheetStatusPicker==='function' && activePersonIndex!==null)renderSheetStatusPicker();}catch(e){}
              log('v54 status screen refreshed');
            }
          }
        }catch(e){}
        try{repairAvatarImages();}catch(e){}
      };
      setInterval(syncAll,2000);
      document.addEventListener('visibilitychange',()=>{if(!document.hidden)syncAll();});
      window.addEventListener('focus',syncAll);
      repairAvatarImages();
    }catch(e){warn('v54 boot sync',e)}
  }

  /* v62: 푸시로 받은 영상통화가 아직 유효한지 발신자에게 확인한 뒤 받기/거절 창을 연다. */
  const vvSleep=ms=>new Promise(r=>setTimeout(r,ms));
  window.__vvRinging=function(from){
    const w=window.__vvWait;
    if(!w||w.from!==from)return;
    if(videoPeer||videoIncomingFrom)return;
    window.__vvWait=null;
    videoIncomingFrom=from;videoTargetUser=from;videoCallRole='callee';
    showIncomingVideoCall(from);
    log('v62 call still ringing, shown',from);
    if(w.accept)setTimeout(()=>{try{acceptVideoCall();}catch(e){warn('auto accept',e)}},300);
  };
  window.verifyAndShowIncomingVideo=async function(d){
    try{
      const from=d&&d.from;if(!from)return;
      const N=window.WoorijipNative;
      window.__vvSeen=window.__vvSeen||{};
      const key=from+'|'+(d.sentTime||'');
      if(window.__vvSeen[key])return;window.__vvSeen[key]=Date.now();
      const accept=d.action==='accept';
      const end=(msg,missed)=>{
        window.__vvWait=null;
        try{stopIncomingRinging();}catch(e){}
        try{N&&N.clearPendingPush&&N.clearPendingPush();}catch(e){}
        if(missed){try{saveMissedVideoCall(from);}catch(e){}}
        if(msg){try{showToast(msg);}catch(e){}}
        log('v62 incoming video dropped:',msg||'stale',from);
      };
      const age=d.sentTime?(Date.now()-Number(d.sentTime)):0;
      if(age>45000){end(accept?'이미 종료된 영상통화예요.':'부재중 영상통화가 있어요.',!accept);return;}
      if(videoPeer)return;
      if(videoIncomingFrom===from){if(accept){try{acceptVideoCall();}catch(e){}}return;}
      window.__vvWait={from,accept};
      try{if(typeof initVideoCalling==='function')initVideoCalling();}catch(e){}
      let waited=0;
      while(waited<6000&&!(videoChannel&&videoChannel.__ready)){await vvSleep(100);waited+=100;if(!window.__vvWait||window.__vvWait.from!==from)return;}
      for(let i=0;i<3;i++){
        sendVideoSignal({type:'poll',from:currentUser,to:from});
        await vvSleep(1500);
        if(!window.__vvWait||window.__vvWait.from!==from)return;
      }
      if(window.__vvWait&&window.__vvWait.from===from)end(accept?'이미 종료된 영상통화예요.':'부재중 영상통화가 있어요.',!accept);
    }catch(e){warn('verifyAndShowIncomingVideo',e)}
  };
  /* v62: 푸시 수신 기록 보기 — 홈 화면의 '완후율' 제목을 1.5초 길게 누르면 표시 */
  (function(){
    let lp=null;
    document.addEventListener('touchstart',e=>{
      try{if(e.target.closest&&e.target.closest('.home-header .title')){clearTimeout(lp);lp=setTimeout(()=>{try{alert('최근 푸시 수신·위치 전송 기록\\n\\n'+(window.WoorijipNative?.getPushLog?.()||'기록 없음')+'\\n\\n최근 위치 전송\\n'+(window.WoorijipNative?.getLocationLog?.()||'기록 없음'))}catch(_){}} ,1500);}}catch(_){}
    },{passive:true});
    ['touchend','touchmove','touchcancel'].forEach(ev=>document.addEventListener(ev,()=>clearTimeout(lp),{passive:true}));
  })();

  /* v63: 안드로이드 뒤로가기 — 다른 화면이면 홈으로, 홈이면 앱 밖으로(백그라운드로) 이동. 네이티브가 호출한다. */
  window.__woorijipBack=function(){
    try{
      const vis=id=>{const e=document.getElementById(id);return !!(e&&e.classList.contains('show'));};
      if(vis('videoCallOverlay')||vis('videoIncomingOverlay')){try{showToast('통화 중에는 종료/거절 버튼을 사용해 주세요');}catch(e){}return 'handled';}
      if(vis('lightbox')){try{closeLightbox();}catch(e){}return 'handled';}
      const popups=['personOverlay','locationDetailOverlay','placeLongPressOverlay','placeDetailOverlay','memberModal'];
      const home=document.getElementById('home');
      const onHome=!!(home&&home.classList.contains('active'));
      if(!onHome){goToPage('home');return 'handled';}
      if(popups.some(vis)){closeOverlaysForNavigation();return 'handled';}
      return 'exit';
    }catch(e){return 'exit';}
  };
  /* v28: native GPS가 실제로 들어오는지 WebView console/localStorage에 기록 */
  function repairStaleLocationLabels(){
    try{
      if(!Array.isArray(window.familyLocationData))return;
      const now=Date.now();
      document.querySelectorAll('.person').forEach((el,i)=>{
        const name=(window.family&&window.family[i])||el.querySelector('.name')?.textContent?.trim()||'';
        const loc=window.familyLocationData.find(x=>x.user_name===name);
        if(!loc?.updated_at)return;
        const age=now-new Date(loc.updated_at).getTime();
        if(Number.isFinite(age)&&age>15*60*1000){
          const p=el.querySelector('.place');if(p)p.textContent='업데이트 지연';
        }
      });
    }catch(e){}
  }

  function installGpsDiagnostics(){
    if(window.__v28GpsInstalled)return;window.__v28GpsInstalled=true;
    window.handleNativeLocation=(lat,lng,acc)=>{
      const msg={lat,lng,accuracy:acc,time:new Date().toISOString()};
      console.log('[v28 GPS UPDATE]',JSON.stringify(msg));
      try{localStorage.setItem('woorijipLastNativeGps',JSON.stringify(msg))}catch(e){}
    };
    window.addEventListener('native-location-update',e=>console.log('[v28 GPS EVENT]',JSON.stringify(e.detail||{})));
    log('v28 GPS diagnostics installed');
  }

  /* 기존 v20/v21/v23 wrapper와 충돌하지 않도록 v25 wrapper가 최종 진입점이 되게 반복 확인 */
  function installAll(){wrapPhoto();wrapIncomingVideo();wrapVideoSignal();wrapVideoStart();wrapVideoAccept();installVideoDiagnostics();installGpsDiagnostics();repairAvatarImages();repairStaleLocationLabels();}

  let v55SyncTimer=null;
  async function v55SyncRemoteState(){
    try{
      if(typeof sb==='undefined')return;
      if(!(await ensureAuth()))return;
      const p=await sb.from('family_profile_photos').select('member_name,photo_data,updated_at');
      if(!p.error && Array.isArray(p.data) && typeof family!=='undefined'){
        const map={};p.data.forEach(r=>{if(r?.member_name&&v48ValidPhoto(r.photo_data))map[r.member_name]=r.photo_data;});
        const next=family.map(name=>map[name]||'');
        if(JSON.stringify(profilePhotos||[])!==JSON.stringify(next)){
          profilePhotos=next;localStorage.setItem('woorijipProfilePhotos',JSON.stringify(next));
          try{renderFamily();renderBackgroundFamily();renderBackgroundDashboard();}catch(e){}
          try{repairAvatarImages();}catch(e){}
          log('v55 profile screen refreshed');
        }
      }else if(p.error){warn('v55 profile poll',p.error.message)}
    }catch(e){warn('v55 profile poll exception',e)}
    try{
      const q=await sb.from('family_status').select('user_name,status_emoji,status_text,updated_at');
      if(!q.error && Array.isArray(q.data)){
        const next={};q.data.forEach(r=>next[r.user_name]=r);
        const changed=JSON.stringify(familyStatusData||{})!==JSON.stringify(next);
        familyStatusData=next;
        if(changed){try{renderFamilyStatusHome()}catch(e){};try{if(typeof renderSheetStatusPicker==='function'&&activePersonIndex!==null)renderSheetStatusPicker()}catch(e){};log('v55 status screen refreshed');}
      }else if(q.error){warn('v55 status poll',q.error.message)}
    }catch(e){warn('v55 status poll exception',e)}
  }
  function startV55RemoteSync(){
    if(v55SyncTimer)return;
    v55SyncRemoteState();
    v55SyncTimer=setInterval(v55SyncRemoteState,2000);
    document.addEventListener('visibilitychange',()=>{if(!document.hidden)v55SyncRemoteState()});
    window.addEventListener('focus',v55SyncRemoteState);
  }

  async function boot(){
    await ensureAuth();
    startV55RemoteSync();
    try{if(typeof initVideoCalling==='function')await initVideoCalling();}catch(e){warn('video init',e)}
    installAll();
    if(typeof initDmBroadcast==='function')try{await initDmBroadcast()}catch(e){}
    if(typeof pollDm==='function')try{await pollDm()}catch(e){}
    try{if(typeof v44BootSync==='function')await v44BootSync();}catch(e){warn('v54 realtime boot',e)}
    log('v55 boot complete');
  }
  setTimeout(boot,1200);
  let tick=0;
  setInterval(()=>{
    installAll();
    tick++;
    if(tick%3===0&&typeof initDmBroadcast==='function'&&document.getElementById('dm')?.classList.contains('active')){
      try{initDmBroadcast();pollDm()}catch(e){}
    }
    if(tick%10===0&&typeof window.loadFamilyLocations==='function'){
      try{window.loadFamilyLocations()}catch(e){}
    }
  },1000);
})();
</script>`;
html=html.replace(/<\/body>/i,css+js+'\n</body>');
/* v70: 일정 등록 안정화 + 기간 일정 지원
   - 시작일/종료일을 입력하면 날짜별 schedule_items 행으로 저장
   - 시작일=종료일이면 기존과 같은 하루 일정
   - 기간이 지정되면 반복은 자동으로 해제
   - 저장 오류를 구체적으로 표시
   - 기존 인라인 onclick 대신 window.saveSched를 직접 호출
*/
const v70SchedulePatch=`
<style id="v71-schedule-fix-style">
  .schedule-period-row{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin:8px 0}
  .schedule-period-label{font-size:12px;color:var(--muted,#7b8494);margin:0 0 4px 2px;display:block}
  .schedule-period-note{font-size:12px;color:var(--muted,#7b8494);margin:-2px 0 8px}
</style>
<script id="v71-schedule-fix-script">
(function(){
  'use strict';
  /* v74: 일정 메모칸 값을 읽어 schedule_items.memo 로 함께 저장한다. 메모칸을 못 찾으면 null(기존 메모 유지) */
  window.__v74GetMemo=function(){
    var ids=['schedMemo','schedNote','schedNotes','schedMemoText','schedDesc','schedDetail','schedComment'];
    for(var i=0;i<ids.length;i++){var e=document.getElementById(ids[i]);if(e)return String(e.value||'').trim();}
    var f=document.getElementById('schedForm');if(!f)return null;
    var known={schedText:1,schedTime:1,schedStartDate:1,schedEndDate:1,schedReminder:1,schedRepeat:1,schedAssigned:1,schedCompleted:1};
    var els=f.querySelectorAll('textarea,input[type=text],input:not([type])');
    for(var j=0;j<els.length;j++){if(!known[els[j].id]){console.log('[v74] memo field:',els[j].id||els[j].name||els[j].tagName);return String(els[j].value||'').trim();}}
    return null;
  };
  function v72Today(){
    const t=new Date();
    return t.getFullYear()+'-'+String(t.getMonth()+1).padStart(2,'0')+'-'+String(t.getDate()).padStart(2,'0');
  }
  function v70DateShift(ymd,n){
    /* v72: 예전 방식(로컬 자정 -> toISOString)은 한국 시간대에서 날짜가 안 넘어가 같은 날짜를 3660번 저장했다 */
    const p=String(ymd).split('-').map(Number);
    return new Date(Date.UTC(p[0],p[1]-1,p[2]+n)).toISOString().slice(0,10);
  }
  function v70Dates(a,b){
    const out=[]; if(!a||!b)return out;
    let cur=a, guard=0;
    while(cur<=b && guard++<400){out.push(cur);cur=v70DateShift(cur,1);}
    return out;
  }
  function v70PeriodUI(){
    const a=document.getElementById('schedStartDate'),b=document.getElementById('schedEndDate'),r=document.getElementById('schedRepeat');
    if(!a||!b)return;
    if(!a.value){a.value=(typeof selectedDate!=='undefined'&&selectedDate)||v72Today()}
    if(!b.value)b.value=a.value;
    if(b.value<a.value)b.value=a.value;
    const isPeriod=a.value!==b.value;
    if(r){
      if(isPeriod){r.value='none';r.disabled=true;}
      else r.disabled=false;
    }
    const note=document.getElementById('schedPeriodNote');
    if(note)note.textContent=isPeriod?a.value+' ~ '+b.value+' 기간 동안 매일 일정으로 등록됩니다.':'하루 일정으로 등록됩니다. 여러 날이면 종료일을 바꿔주세요.';
  }
  function v70InjectPeriodFields(){
    const form=document.getElementById('schedForm');
    if(!form||document.getElementById('schedStartDate'))return;
    const time=document.getElementById('schedTime');
    if(!time)return;
    const wrap=document.createElement('div');
    wrap.className='schedule-period-row';
    wrap.innerHTML='<div><label class="schedule-period-label">시작일</label><input id="schedStartDate" class="field" type="date"></div><div><label class="schedule-period-label">종료일</label><input id="schedEndDate" class="field" type="date"></div>';
    time.parentNode.insertBefore(wrap,time);
    const note=document.createElement('div');note.id='schedPeriodNote';note.className='schedule-period-note';wrap.parentNode.insertBefore(note,time);
    const today=(typeof selectedDate!=='undefined'&&selectedDate)||v72Today();
    document.getElementById('schedStartDate').value=today;
    document.getElementById('schedEndDate').value=today;
    document.getElementById('schedStartDate').addEventListener('change',v70PeriodUI);
    document.getElementById('schedEndDate').addEventListener('change',v70PeriodUI);
    v70PeriodUI();
  }
  function v70PatchToggle(){
    try{
      const old=window.toggleSchedForm;
      if(typeof old!=='function'||old.__v70)return;
      function wrapped(){old.apply(this,arguments);setTimeout(()=>{
        v70InjectPeriodFields();
        const a=document.getElementById('schedStartDate'),b=document.getElementById('schedEndDate');
        if(a&&b){const d=(typeof selectedDate!=='undefined'&&selectedDate)||v72Today();a.value=d;b.value=d;v70PeriodUI();}
      },30)}
      wrapped.__v70=true;window.toggleSchedForm=wrapped;
    }catch(e){console.warn('[v70] toggle patch',e)}
  }
  async function v70SaveSched(){
    try{
      const start=document.getElementById('schedStartDate')?.value || ((typeof selectedDate!=='undefined'&&selectedDate)||'');
      const end=document.getElementById('schedEndDate')?.value || start;
      const time=document.getElementById('schedTime')?.value||'00:00';
      const content=(document.getElementById('schedText')?.value||'').trim();
      const reminder=Number(document.getElementById('schedReminder')?.value||0);
      const repeat=document.getElementById('schedRepeat')?.value||'none';
      const assigned=document.getElementById('schedAssigned')?.value||'';
      const memoV=window.__v74GetMemo?window.__v74GetMemo():null;const memoObj=(memoV===null?{}:{memo:memoV});
      const completed=!!document.getElementById('schedCompleted')?.checked;
      if(!start){alert('시작일을 선택해주세요.');return;}
      if(!end||end<start){alert('종료일은 시작일보다 빠를 수 없습니다.');return;}
      if(!content){alert('일정 내용을 입력해주세요.');return;}
      if(typeof sb==='undefined'||!sb){alert('일정 저장 연결이 준비되지 않았습니다. 잠시 후 다시 시도해주세요.');return;}
      if(typeof currentUser==='undefined'||!currentUser){alert('현재 가족 구성원을 확인할 수 없습니다. 다시 로그인/선택 후 시도해주세요.');return;}
      if(reminder>0&&typeof requestReminderPermission==='function')await requestReminderPermission();
      const dates=v70Dates(start,end);
      if(!dates.length){alert('일정 기간을 확인해주세요.');return;}
      if(dates.length>366){alert('기간은 최대 366일까지 등록할 수 있어요.');return;}
      /* v77: 반복 일정(묶음 ID·종료일), 수정 범위 선택, 일반→반복 전환, 공휴일 제한은 앱 본래 저장 로직에 맡긴다 */
      const v77Editing=typeof editingSchedId!=='undefined'&&editingSchedId;
      if((v77Editing||(repeat!=='none'&&dates.length===1))&&typeof window.__baseSaveSched==='function'){
        if(!v77Editing&&start&&typeof selectedDate!=='undefined'&&selectedDate!==start)selectedDate=start;
        await window.__baseSaveSched();
        return;
      }
      /* 수정은 기존 단일 행 수정 방식을 유지 */
      if(typeof editingSchedId!=='undefined'&&editingSchedId){
        const {error}=await sb.from('schedule_items').update({time,content,completed,repeat_type:repeat,assigned_to:assigned,...memoObj}).eq('id',editingSchedId);
        if(error)throw error;
        editingSchedId=null;
      }else{
        /* 기간 일정은 날짜별 행으로 저장. 기간이 하루가 아니면 반복은 사용하지 않음 */
        const actualRepeat=dates.length>1?'none':repeat;
        const finalDates=actualRepeat!=='none'&&typeof addRepeatDates==='function'?[start,...addRepeatDates(start,actualRepeat,11)]:dates;
        const rows=finalDates.map(date=>({date,time,content,reminder_minutes:reminder,created_by:currentUser,completed:false,repeat_type:actualRepeat,assigned_to:assigned,...memoObj}));
        const {error}=await sb.from('schedule_items').insert(rows);
        if(error)throw error;
      }
      const form=document.getElementById('schedForm');if(form)form.style.display='none';
      if(typeof initSchedule==='function')await initSchedule();
      if(typeof renderCalendar==='function')try{renderCalendar()}catch(e){}
      if(typeof renderSchedList==='function')try{renderSchedList()}catch(e){}
      if(typeof showToast==='function')showToast(dates.length>1?'기간 일정이 등록됐어요.':'일정이 등록됐어요.');
    }catch(e){
      console.error('[v70] schedule save failed',e);
      alert('일정 저장 실패: '+(e?.message||e||'알 수 없는 오류'));
    }
  }
  function install(){
    v70InjectPeriodFields();v70PatchToggle();
    const btns=document.querySelectorAll('#schedForm button.save');
    btns.forEach(btn=>{btn.onclick=function(ev){ev?.preventDefault?.();v70SaveSched();};});
    document.querySelectorAll('[onclick="saveSched()"], [onclick="saveSched();"]').forEach(el=>el.setAttribute('onclick','window.saveSched()'));
    window.saveSched=v70SaveSched;
  }
  window.__v70ScheduleInstall=install;
  if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',()=>{install();setTimeout(install,500);setTimeout(install,1500)});
  else {install();setTimeout(install,500);setTimeout(install,1500)}
  window.addEventListener('load',()=>{setTimeout(install,300);});
})();
</script>`;
html=html.replace(/<input\s+id=[\"']schedTime[\"'][^>]*>/i,(m)=>`<div class=\"schedule-period-row\"><div><label class=\"schedule-period-label\">시작일</label><input id=\"schedStartDate\" class=\"field\" type=\"date\"></div><div><label class=\"schedule-period-label\">종료일</label><input id=\"schedEndDate\" class=\"field\" type=\"date\"></div></div><div id=\"schedPeriodNote\" class=\"schedule-period-note\"></div>`+m);
html=html.replace(/<\/body>/i,v70SchedulePatch+'\n</body>');
/* v71: 일정 조회/중복저장 안정화 */
const v71SchedulePatch=`
<script id="v71-schedule-fix">
(function(){
  'use strict';
  let v71Saving=false;
  async function v71LoadSchedule(){
    try{
      if(typeof sb==='undefined'||!sb)return;
      const q=await (async function(){
        const all=[];let from=0;
        for(let pg=0;pg<30;pg++){
          const r=await sb.from('schedule_items').select('*').order('date',{ascending:true}).order('time',{ascending:true}).order('id',{ascending:true}).range(from,from+999);
          if(r.error)return {data:null,error:r.error};
          const part=r.data||[];all.push.apply(all,part);
          if(part.length<1000)break;
          from+=1000;
        }
        const seen={};const out=[];
        all.forEach(function(row){
          const k=[row.date,row.time,row.content,row.created_by,row.repeat_type,row.repeat_group_id,row.assigned_to,row.source_type,row.source_id].join('|');
          if(seen[k])return;seen[k]=1;out.push(row);
        });
        return {data:out,error:null};
      })();
      if(q.error){console.warn('[v71] schedule load:',q.error.message);return;}
      const next={};
      (q.data||[]).forEach(row=>{
        const key=row.date ? String(row.date).slice(0,10) : '';
        if(!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(key))return;
        (next[key] ||= []).push({id:row.id,time:row.time||'00:00',text:row.content||'',memo:row.memo||'',createdBy:row.created_by||'',reminderMinutes:Number(row.reminder_minutes||0),completed:!!row.completed,repeatType:row.repeat_type||'none',repeatGroupId:row.repeat_group_id||null,repeatUntil:row.repeat_until||null,assignedTo:row.assigned_to||'',sourceType:row.source_type||null,sourceId:row.source_id||null});
      });
      console.log('[v73] schedule rows=',(q.data||[]).length,'days=',Object.keys(next).length,'selectedDate=',typeof selectedDate!=='undefined'?selectedDate:'?');
      /* v73: scheduleData가 const로 선언된 원본 앱에서도 안전하게 갱신한다.
         통째로 재대입하면 TypeError가 나서 아래 render 함수가 실행되지 않을 수 있다. */
      if(typeof scheduleData!=='undefined'){
        try{
          Object.keys(scheduleData).forEach(function(k){delete scheduleData[k];});
          Object.keys(next).forEach(function(k){scheduleData[k]=next[k];});
        }catch(e){console.warn('[v73] scheduleData update failed',e);}
      }
      try{if(typeof renderCalendar==='function')renderCalendar();}catch(e){console.warn('[v73] renderCalendar failed',e);}
      try{if(typeof renderSchedList==='function')renderSchedList();}catch(e){console.warn('[v73] renderSchedList failed',e);}
      try{if(typeof renderHomeSchedule==='function')renderHomeSchedule();}catch(e){console.warn('[v73] renderHomeSchedule failed',e);}
      if(typeof syncScheduleReminders==='function')syncScheduleReminders(q.data||[]);
    }catch(e){console.warn('[v71] schedule load exception:',e)}
  }
  async function v71Save(){
    if(v71Saving)return; v71Saving=true;
    try{
      const start=document.getElementById('schedStartDate')?.value || ((typeof selectedDate!=='undefined'&&selectedDate)||'');
      const end=document.getElementById('schedEndDate')?.value || start;
      const time=document.getElementById('schedTime')?.value||'00:00';
      const content=(document.getElementById('schedText')?.value||'').trim();
      const reminder=Number(document.getElementById('schedReminder')?.value||0);
      const repeat=document.getElementById('schedRepeat')?.value||'none';
      const assigned=document.getElementById('schedAssigned')?.value||'';
      const memoV=window.__v74GetMemo?window.__v74GetMemo():null;const memoObj=(memoV===null?{}:{memo:memoV});
      const completed=!!document.getElementById('schedCompleted')?.checked;
      if(!start){alert('시작일을 선택해주세요.');return;}
      if(!end||end<start){alert('종료일은 시작일보다 빠를 수 없습니다.');return;}
      if(!content){alert('일정 내용을 입력해주세요.');return;}
      if(typeof sb==='undefined'||!sb){alert('일정 저장 연결이 준비되지 않았습니다.');return;}
      const dates=[];let cur=start,guard=0;
      const shiftDay=function(ymd,n){const p=String(ymd).split('-').map(Number);return new Date(Date.UTC(p[0],p[1]-1,p[2]+n)).toISOString().slice(0,10);};
      while(cur<=end&&guard++<400){dates.push(cur);cur=shiftDay(cur,1);}
      if(dates.length>366){alert('기간은 최대 366일까지 등록할 수 있어요.');return;}
      if(reminder>0&&typeof requestReminderPermission==='function')await requestReminderPermission();
      /* v77: 반복 일정(묶음 ID·종료일), 수정 범위 선택, 일반→반복 전환, 공휴일 제한은 앱 본래 저장 로직에 맡긴다 */
      const v77Editing=typeof editingSchedId!=='undefined'&&editingSchedId;
      if((v77Editing||(repeat!=='none'&&dates.length===1))&&typeof window.__baseSaveSched==='function'){
        if(!v77Editing&&start&&typeof selectedDate!=='undefined'&&selectedDate!==start)selectedDate=start;
        await window.__baseSaveSched();
        return;
      }
      if(typeof editingSchedId!=='undefined'&&editingSchedId){
        const {error}=await sb.from('schedule_items').update({time,content,completed,repeat_type:repeat,assigned_to:assigned,...memoObj}).eq('id',editingSchedId);
        if(error)throw error; editingSchedId=null;
      }else{
        const actualRepeat=dates.length>1?'none':repeat;
        const finalDates=actualRepeat!=='none'&&typeof addRepeatDates==='function'?[start,...addRepeatDates(start,actualRepeat,11)]:dates;
        const rows=finalDates.map(date=>({date,time,content,reminder_minutes:reminder,created_by:currentUser,completed:false,repeat_type:actualRepeat,assigned_to:assigned,...memoObj}));
        const {error}=await sb.from('schedule_items').insert(rows);
        if(error)throw error;
      }
      const form=document.getElementById('schedForm');if(form)form.style.display='none';
      await v71LoadSchedule();
      if(typeof showToast==='function')showToast(dates.length>1?'기간 일정이 등록됐어요.':'일정이 등록됐어요.');
    }catch(e){console.error('[v71] schedule save failed',e);alert('일정 저장 실패: '+(e?.message||e||'알 수 없는 오류'));}
    finally{setTimeout(()=>{v71Saving=false},700);}
  }
  window.__v71LoadSchedule=v71LoadSchedule; window.saveSched=v71Save;
  function install(){document.querySelectorAll('#schedForm button.save,[onclick="saveSched()"],[onclick="saveSched();"]').forEach(btn=>{btn.onclick=function(ev){ev?.preventDefault?.();v71Save();};btn.setAttribute('onclick','window.saveSched()');});}
  if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',()=>{install();setTimeout(install,500);setTimeout(v71LoadSchedule,1200)});else{install();setTimeout(install,500);setTimeout(v71LoadSchedule,1200)}
  window.addEventListener('load',()=>{install();setTimeout(v71LoadSchedule,800)});
  window.addEventListener('focus',()=>setTimeout(v71LoadSchedule,200));
  document.addEventListener('visibilitychange',()=>{if(!document.hidden)setTimeout(v71LoadSchedule,200)});
  setInterval(v71LoadSchedule,30000);
})();
</script>`;
/* v72: 원본 일정 조회(최대 1000행)와 실시간 새로고침 폭주를 안정화 */
const v72FetchAll=`await (async function(){
const all=[];let from=0;
for(let pg=0;pg<30;pg++){
  const r=await sb.from('schedule_items').select('*').order('date',{ascending:true}).order('time',{ascending:true}).order('id',{ascending:true}).range(from,from+999);
  if(r.error)return {data:null,error:r.error};
  const part=r.data||[];all.push.apply(all,part);
  if(part.length<1000)break;
  from+=1000;
}
const seen={};const out=[];
all.forEach(function(row){
  const k=[row.date,row.time,row.content,row.created_by,row.repeat_type,row.repeat_group_id,row.assigned_to,row.source_type,row.source_id].join('|');
  if(seen[k])return;seen[k]=1;out.push(row);
});
return {data:out,error:null};
})()`;
html=html.replace(/await\s+sb\s*\.from\(\s*'schedule_items'\s*\)\s*\.select\(\s*'\*'\s*\)\s*\.order\(\s*'time',\s*\{\s*ascending:\s*true\s*\}\s*\)/,()=>v72FetchAll);
html=html.replace(/\(\)\s*=>\s*initSchedule\(\)/,()=>"() => { clearTimeout(window.__schedDeb); window.__schedDeb=setTimeout(function(){ initSchedule(); },700); }");
html=html.slice(0,html.lastIndexOf('</body>'))+v71SchedulePatch+'\n</body>';
html=html.replace(/onclick=["']saveSched\(\)["']/g,'onclick="window.saveSched()"');

fs.writeFileSync(htmlPath,html);
EOF2
cat > scripts/bundle-native.mjs <<'EOF2'
import {build} from 'esbuild';await build({entryPoints:['./native/native-bridge.js'],bundle:true,format:'esm',platform:'browser',target:'es2022',outfile:'www/native-bridge.js'});
EOF2
npm install
node --check scripts/prepare-web.mjs
node --check scripts/bundle-native.mjs
npm run build
npx cap add android
npx cap sync android
cat > scripts/patch-android.mjs <<'EOF2'
import fs from 'node:fs';
const m='android/app/src/main/AndroidManifest.xml';
let s=fs.readFileSync(m,'utf8');
const perms=['ACCESS_COARSE_LOCATION','ACCESS_FINE_LOCATION','ACCESS_BACKGROUND_LOCATION','FOREGROUND_SERVICE','FOREGROUND_SERVICE_LOCATION','POST_NOTIFICATIONS','CAMERA','RECORD_AUDIO','MODIFY_AUDIO_SETTINGS','USE_FULL_SCREEN_INTENT','VIBRATE','SYSTEM_ALERT_WINDOW','RECEIVE_BOOT_COMPLETED','REQUEST_IGNORE_BATTERY_OPTIMIZATIONS'];
for(const p of perms){
  const line=`<uses-permission android:name="android.permission.${p}" />`;
  if(!s.includes(`android.permission.${p}`))s=s.replace('<application',line+'\n    <application');
}
if(!s.includes('NativeLocationService')){
  s=s.replace('</application>',
    '<service android:name=".NativeLocationService" android:exported="false" android:foregroundServiceType="location" />\n'+
    '  <service android:name=".MyFirebaseService" android:exported="false"><intent-filter><action android:name="com.google.firebase.MESSAGING_EVENT"/></intent-filter></service>\n'+
    '  <service android:name=".CallRingService" android:exported="false" android:foregroundServiceType="shortService" />\n'+
    '  <receiver android:name=".CallActionReceiver" android:exported="false" />\n'+
    '  <receiver android:name=".BootReceiver" android:exported="true"><intent-filter><action android:name="android.intent.action.BOOT_COMPLETED"/><action android:name="android.intent.action.MY_PACKAGE_REPLACED"/><action android:name="android.intent.action.TIME_SET"/><action android:name="android.intent.action.TIMEZONE_CHANGED"/></intent-filter></receiver>\n'+
    '  </application>');
}
/* v80: 시간대별 동적 앱 아이콘.
   - MainActivity: MAIN/LAUNCHER 인텐트 필터를 떼고 exported="true" 와 기존 동작(딥링크/알림 클릭)은 유지.
   - activity-alias 3개(LauncherMorning/Afternoon/Night) 중 매니페스트 기본값은 LauncherNight 하나만 enabled=true. */
if(!s.includes('LauncherMorning')){
  const actRe=/<activity\b[^>]*android:name="(?:\.|com\.woorijip\.family\.)MainActivity"[^>]*>[\s\S]*?<\/activity>/;
  const actMatch=s.match(actRe);
  if(!actMatch){console.error('[v80] MainActivity activity block not found in AndroidManifest.xml');process.exit(1);}
  let act=actMatch[0];
  const inner=act.slice(act.indexOf('>')+1, act.lastIndexOf('</activity>'));
  const inner2=inner.replace(/<intent-filter\b[^>]*>[\s\S]*?<\/intent-filter>/g, block=>{
    const isLauncher=block.includes('android.intent.action.MAIN')&&block.includes('android.intent.category.LAUNCHER');
    return isLauncher?'':block;
  });
  if(inner2===inner){console.error('[v80] MAIN/LAUNCHER intent-filter not found in MainActivity');process.exit(1);}
  act=act.replace(inner,inner2);
  if(!/android:exported\s*=\s*"true"/.test(act))act=act.replace(/android:name="(?:\.|com\.woorijip\.family\.)MainActivity"/,'android:name=".MainActivity" android:exported="true"');
  s=s.replace(actMatch[0],act);
  const aliases=[
    ['LauncherMorning','ic_launcher_morning',false],
    ['LauncherAfternoon','ic_launcher_afternoon',false],
    ['LauncherNight','ic_launcher_night',true]
  ].map(([cls,icon,enabled])=>
    '  <activity-alias android:name=".'+cls+'" android:targetActivity=".MainActivity" android:exported="true" android:enabled="'+(enabled?'true':'false')+'" android:label="@string/app_name" android:icon="@mipmap/'+icon+'">\n'+
    '      <intent-filter>\n'+
    '          <action android:name="android.intent.action.MAIN" />\n'+
    '          <category android:name="android.intent.category.LAUNCHER" />\n'+
    '      </intent-filter>\n'+
    '  </activity-alias>\n'
  ).join('');
  s=s.replace('</application>',aliases+'  </application>');
}
/* v83: 키보드가 올라오면 WebView가 키보드 위까지 리사이즈되도록 명시한다.
   (setOnApplyWindowInsetsListener는 systemBars()만 패딩하고 ime() 인셋은 건드리지 않으므로
   adjustResize와 충돌해 빈 여백이 생기지 않는다.) */
if(!/android:windowSoftInputMode/.test(s)){
  s=s.replace(/(<activity\b[^>]*android:name="(?:\.|com\.woorijip\.family\.)MainActivity")/, '$1 android:windowSoftInputMode="adjustResize"');
}
fs.writeFileSync(m,s);
const aliasCount=(s.match(/<activity-alias\b/g)||[]).length;
console.log('[v80] manifest patched: aliases='+aliasCount);
console.log('[v83] windowSoftInputMode adjustResize:', /android:windowSoftInputMode="adjustResize"/.test(s));
if(aliasCount!==3)process.exit(1);
EOF2
test -f scripts/patch-android.mjs
node --check scripts/patch-android.mjs
node scripts/patch-android.mjs
python3 - <<'PY'
from pathlib import Path
root=Path('android/build.gradle');s=root.read_text()
if 'com.google.gms:google-services' not in s:s=s.replace('dependencies {',"dependencies {\n        classpath 'com.google.gms:google-services:4.4.3'",1)
root.write_text(s)
app=Path('android/app/build.gradle');s=app.read_text();deps=[]
if 'play-services-location' not in s:deps.append("implementation 'com.google.android.gms:play-services-location:21.3.0'")
if 'firebase-messaging' not in s:deps.append("implementation 'com.google.firebase:firebase-messaging:24.1.0'")
if 'work-runtime' not in s:deps.append("implementation 'androidx.work:work-runtime:2.9.1'")
# v90: 50MB 초과 채팅 동영상 자동 압축(Media3 Transformer)
if 'media3-transformer' not in s:deps.append("implementation 'androidx.media3:media3-transformer:1.8.1'")
if 'media3-effect' not in s:deps.append("implementation 'androidx.media3:media3-effect:1.8.1'")
if deps:s+='\n\ndependencies {\n'+'\n'.join('  '+d for d in deps)+'\n}\n'
if 'com.google.gms.google-services' not in s:s+="\napply plugin: 'com.google.gms.google-services'\n"
app.write_text(s)
PY
# v63: 앱 이름 '완후율' + 가족 사진 앱 아이콘 (사진은 아래 base64로 포함, 빌드 때 JDK로 모든 해상도 생성)
cat > icon-master.b64 <<'EOF2'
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
EOF2
base64 -d icon-master.b64 > icon-master.jpg
cat > IconGen.java <<'EOF2'
import java.awt.*;import java.awt.geom.*;import java.awt.image.*;import java.io.*;import javax.imageio.*;
public class IconGen{
  static BufferedImage master;
  static BufferedImage scaled(int d){
    BufferedImage cur=master;
    while(cur.getWidth()/2>=d){
      BufferedImage n=new BufferedImage(cur.getWidth()/2,cur.getHeight()/2,BufferedImage.TYPE_INT_ARGB);
      Graphics2D g=n.createGraphics();g.setRenderingHint(RenderingHints.KEY_INTERPOLATION,RenderingHints.VALUE_INTERPOLATION_BILINEAR);
      g.drawImage(cur,0,0,n.getWidth(),n.getHeight(),null);g.dispose();cur=n;
    }
    BufferedImage out=new BufferedImage(d,d,BufferedImage.TYPE_INT_ARGB);
    Graphics2D g=out.createGraphics();g.setRenderingHint(RenderingHints.KEY_INTERPOLATION,RenderingHints.VALUE_INTERPOLATION_BICUBIC);
    g.drawImage(cur,0,0,d,d,null);g.dispose();return out;
  }
  // shape 0: 배경 없음(투명), 1: 둥근 사각형 배경, 2: 원형 배경
  static BufferedImage make(int size,double diaRatio,int shape){
    BufferedImage out=new BufferedImage(size,size,BufferedImage.TYPE_INT_ARGB);
    Graphics2D g=out.createGraphics();
    g.setRenderingHint(RenderingHints.KEY_ANTIALIASING,RenderingHints.VALUE_ANTIALIAS_ON);
    g.setColor(Color.WHITE);
    if(shape==1)g.fill(new RoundRectangle2D.Double(0,0,size,size,size*0.44,size*0.44));
    if(shape==2)g.fill(new Ellipse2D.Double(0,0,size,size));
    int d=(int)Math.round(size*diaRatio);int off=(size-d)/2;
    BufferedImage layer=new BufferedImage(size,size,BufferedImage.TYPE_INT_ARGB);
    Graphics2D l=layer.createGraphics();
    l.setRenderingHint(RenderingHints.KEY_ANTIALIASING,RenderingHints.VALUE_ANTIALIAS_ON);
    l.fill(new Ellipse2D.Double(off,off,d,d));
    l.setComposite(AlphaComposite.SrcIn);
    l.drawImage(scaled(d),off,off,null);l.dispose();
    g.drawImage(layer,0,0,null);g.dispose();return out;
  }
  static void save(BufferedImage im,File dir,String name)throws Exception{dir.mkdirs();ImageIO.write(im,"png",new File(dir,name));}
  public static void main(String[] a)throws Exception{
    System.setProperty("java.awt.headless","true");
    master=ImageIO.read(new File(a[0]));File res=new File(a[1]);
    String[] dens={"mdpi","hdpi","xhdpi","xxhdpi","xxxhdpi"};double[] sc={1,1.5,2,3,4};
    for(int i=0;i<dens.length;i++){
      File dir=new File(res,"mipmap-"+dens[i]);
      int s=(int)Math.round(48*sc[i]),f=(int)Math.round(108*sc[i]);
      save(make(s,0.84,1),dir,"ic_launcher.png");
      save(make(s,0.92,2),dir,"ic_launcher_round.png");
      save(make(f,72.0/108.0,0),dir,"woorijip_fg.png");
      for(String old:new String[]{"ic_launcher.webp","ic_launcher_round.webp","ic_launcher_foreground.webp"})new File(dir,old).delete();
    }
    System.out.println("icons generated");
  }
}
EOF2
java -Djava.awt.headless=true IconGen.java icon-master.jpg android/app/src/main/res
# v80: 시간대별 동적 앱 아이콘 원본(아침·점심·밤)은 JDK로 모든 해상도 + Adaptive Icon 전경을 만든다.
# 원본은 assets/launcher-icons/*.png (1024x1024). Adaptive 배경색은 각 그림 위쪽 하늘색 평균과 맞춘다.
cat > DynamicIconGen.java <<'EOF2'
import java.awt.*;import java.awt.geom.*;import java.awt.image.*;import java.io.*;import javax.imageio.*;
public class DynamicIconGen{
  static BufferedImage master;static int bgR=255,bgG=255,bgB=255;
  static BufferedImage scaled(int d){
    BufferedImage cur=master;
    while(cur.getWidth()/2>=d){
      BufferedImage n=new BufferedImage(cur.getWidth()/2,cur.getHeight()/2,BufferedImage.TYPE_INT_ARGB);
      Graphics2D g=n.createGraphics();g.setRenderingHint(RenderingHints.KEY_INTERPOLATION,RenderingHints.VALUE_INTERPOLATION_BILINEAR);
      g.drawImage(cur,0,0,n.getWidth(),n.getHeight(),null);g.dispose();cur=n;
    }
    BufferedImage out=new BufferedImage(d,d,BufferedImage.TYPE_INT_ARGB);
    Graphics2D g=out.createGraphics();g.setRenderingHint(RenderingHints.KEY_INTERPOLATION,RenderingHints.VALUE_INTERPOLATION_BICUBIC);
    g.drawImage(cur,0,0,d,d,null);g.dispose();return out;
  }
  // shape 0: 배경 없음(Adaptive 전경), 1: 둥근 사각형 배경(레거시), 2: 원형 배경(레거시 round)
  static BufferedImage make(int size,double diaRatio,int shape){
    BufferedImage out=new BufferedImage(size,size,BufferedImage.TYPE_INT_ARGB);
    Graphics2D g=out.createGraphics();
    g.setRenderingHint(RenderingHints.KEY_ANTIALIASING,RenderingHints.VALUE_ANTIALIAS_ON);
    g.setColor(new Color(bgR,bgG,bgB));
    if(shape==1)g.fill(new RoundRectangle2D.Double(0,0,size,size,size*0.44,size*0.44));
    if(shape==2)g.fill(new Ellipse2D.Double(0,0,size,size));
    int d=(int)Math.round(size*diaRatio);int off=(size-d)/2;
    BufferedImage layer=new BufferedImage(size,size,BufferedImage.TYPE_INT_ARGB);
    Graphics2D l=layer.createGraphics();
    l.setRenderingHint(RenderingHints.KEY_ANTIALIASING,RenderingHints.VALUE_ANTIALIAS_ON);
    l.fill(new Ellipse2D.Double(off,off,d,d));
    l.setComposite(AlphaComposite.SrcIn);
    l.drawImage(scaled(d),off,off,null);l.dispose();
    g.drawImage(layer,0,0,null);g.dispose();return out;
  }
  static void save(BufferedImage im,File dir,String name)throws Exception{dir.mkdirs();ImageIO.write(im,"png",new File(dir,name));}
  public static void main(String[] a)throws Exception{
    // args: <원본 png> <res 디렉터리> <slot: morning|afternoon|night> <배경 hex RRGGBB>
    System.setProperty("java.awt.headless","true");
    master=ImageIO.read(new File(a[0]));File res=new File(a[1]);String slot=a[2];String hex=a[3];
    bgR=Integer.parseInt(hex.substring(0,2),16);bgG=Integer.parseInt(hex.substring(2,4),16);bgB=Integer.parseInt(hex.substring(4,6),16);
    String[] dens={"mdpi","hdpi","xhdpi","xxhdpi","xxxhdpi"};double[] sc={1,1.5,2,3,4};
    for(int i=0;i<dens.length;i++){
      File dir=new File(res,"mipmap-"+dens[i]);
      int s=(int)Math.round(48*sc[i]),f=(int)Math.round(108*sc[i]);
      save(make(s,0.84,1),dir,"ic_launcher_"+slot+".png");
      save(make(s,0.92,2),dir,"ic_launcher_"+slot+"_round.png");
      save(make(f,72.0/108.0,0),dir,"woorijip_fg_"+slot+".png");
    }
    System.out.println("dynamic icons generated: "+slot);
  }
}
EOF2
java -Djava.awt.headless=true DynamicIconGen.java assets/launcher-icons/wanhuyul-family-morning.png android/app/src/main/res morning 99B2CA
java -Djava.awt.headless=true DynamicIconGen.java assets/launcher-icons/wanhuyul-family-afternoon.png android/app/src/main/res afternoon 3C8DD0
java -Djava.awt.headless=true DynamicIconGen.java assets/launcher-icons/wanhuyul-family-night.png android/app/src/main/res night 051836
mkdir -p android/app/src/main/res/mipmap-anydpi-v26 android/app/src/main/res/values
cat > android/app/src/main/res/values/woorijip_icon.xml <<'EOF2'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="woorijip_icon_bg">#FFFFFF</color>
    <color name="woorijip_icon_bg_morning">#99B2CA</color>
    <color name="woorijip_icon_bg_afternoon">#3C8DD0</color>
    <color name="woorijip_icon_bg_night">#051836</color>
</resources>
EOF2
cat > android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml <<'EOF2'
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/woorijip_icon_bg"/>
    <foreground android:drawable="@mipmap/woorijip_fg"/>
</adaptive-icon>
EOF2
cp android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml android/app/src/main/res/mipmap-anydpi-v26/ic_launcher_round.xml
# v80: 시간대별 Adaptive Icon XML (ic_launcher_<slot>.xml / ic_launcher_<slot>_round.xml)
for slot in morning afternoon night; do
  cat > android/app/src/main/res/mipmap-anydpi-v26/ic_launcher_${slot}.xml <<EOF3
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/woorijip_icon_bg_${slot}"/>
    <foreground android:drawable="@mipmap/woorijip_fg_${slot}"/>
</adaptive-icon>
EOF3
  cp android/app/src/main/res/mipmap-anydpi-v26/ic_launcher_${slot}.xml android/app/src/main/res/mipmap-anydpi-v26/ic_launcher_${slot}_round.xml
done
sed -i -E 's#(<string name="(app_name|title_activity_main)">)[^<]*(</string>)#\1완후율\3#' android/app/src/main/res/values/strings.xml
grep -n "app_name\|title_activity_main" android/app/src/main/res/values/strings.xml
ls android/app/src/main/res/mipmap-xxxhdpi

mkdir -p android/app
echo 'eyJwcm9qZWN0X2luZm8iOnsicHJvamVjdF9udW1iZXIiOiIzOTM4Nzc4NTcyMzgiLCJwcm9qZWN0X2lkIjoid29vcmlqaXBmYW1pbHkiLCJzdG9yYWdlX2J1Y2tldCI6Indvb3JpamlwZmFtaWx5LmZpcmViYXNlc3RvcmFnZS5hcHAifSwiY2xpZW50IjpbeyJjbGllbnRfaW5mbyI6eyJtb2JpbGVzZGtfYXBwX2lkIjoiMTozOTM4Nzc4NTcyMzg6YW5kcm9pZDozYWFlZDliN2RlNTIyNDk0MTBiYTc3IiwiYW5kcm9pZF9jbGllbnRfaW5mbyI6eyJwYWNrYWdlX25hbWUiOiJjb20ud29vcmlqaXAuZmFtaWx5In19LCJvYXV0aF9jbGllbnQiOltdLCJhcGlfa2V5IjpbeyJjdXJyZW50X2tleSI6IkFJemFTeUJVYmlVUFk1elBteWpJOFdFalRDZmJpeTBIOWd5T0YxcyJ9XSwic2VydmljZXMiOnsiYXBwaW52aXRlX3NlcnZpY2UiOnsib3RoZXJfcGxhdGZvcm1fb2F1dGhfY2xpZW50IjpbXX19fV0sImNvbmZpZ3VyYXRpb25fdmVyc2lvbiI6IjEifQ=='|base64 --decode > android/app/google-services.json
cat > android/app/src/main/java/com/woorijip/family/MainActivity.java <<'EOF2'
package com.woorijip.family;
import android.Manifest;import android.app.NotificationManager;import android.content.*;import android.content.pm.PackageManager;import android.database.Cursor;import android.media.*;import android.net.Uri;import android.os.*;import android.provider.OpenableColumns;import android.util.Base64;import android.view.View;import android.view.ViewGroup;import android.webkit.*;import android.widget.FrameLayout;import androidx.annotation.NonNull;import androidx.core.app.ActivityCompat;import androidx.core.content.ContextCompat;import com.getcapacitor.BridgeActivity;import com.google.firebase.messaging.FirebaseMessaging;import java.io.*;import java.util.ArrayList;import java.util.List;
public class MainActivity extends BridgeActivity{
  static final int PERM=9001;static final String PREF="woorijip_native";private BroadcastReceiver locationReceiver;private PermissionRequest pendingWebPermission;private GeolocationPermissions.Callback pendingGeoCallback;private String pendingGeoOrigin;private static final int FILE_PICKER=9101;private ValueCallback<Uri[]> pendingFileCallback;
  // v90: 채팅 동영상 — WebView 전체화면 재생, 50MB 초과 동영상 압축 브리지(window.WanhuyulMedia)
  private View videoFullscreenView;private WebChromeClient.CustomViewCallback videoFullscreenCallback;private FrameLayout videoFullscreenContainer;
  private Uri pickedMediaUri;private String pickedMediaName="";private String pickedMediaMime="";private long pickedMediaSize=0;
  static Ringtone woorijipRingtone;static Vibrator woorijipVibrator;static Handler woorijipRingHandler;static Runnable woorijipRingRunnable;
  // v63: 앱이 완전히 꺼져 있어도(=웹뷰 JS가 안 돌고 있어도) MyFirebaseService가 푸시를 받자마자
  // 이 static 메서드를 직접 호출해서 벨/진동을 울릴 수 있도록, 상태를 static으로 옮기고
  // Context를 인자로 받는다(Service에서 호출할 땐 Service 자신이 Context).
  static void startRingingWith(final Context ctx){
    final Handler h=new Handler(Looper.getMainLooper());
    h.post(()->{
      try{
        AudioManager am=(AudioManager)ctx.getSystemService(Context.AUDIO_SERVICE);
        final int mode=am!=null?am.getRingerMode():AudioManager.RINGER_MODE_NORMAL;
        stopRingingStatic();
        if(mode==AudioManager.RINGER_MODE_NORMAL){
          try{
            Uri uri=RingtoneManager.getActualDefaultRingtoneUri(ctx,RingtoneManager.TYPE_RINGTONE);
            woorijipRingtone=RingtoneManager.getRingtone(ctx,uri);
            if(woorijipRingtone!=null){
              if(Build.VERSION.SDK_INT>=21)woorijipRingtone.setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build());
              woorijipRingtone.play();
            }
          }catch(Exception e){android.util.Log.w("WoorijipCall","ringtone",e);}
        }
        if(mode!=AudioManager.RINGER_MODE_SILENT){
          Vibrator v=(Vibrator)ctx.getSystemService(Context.VIBRATOR_SERVICE);
          if(v!=null){
            woorijipVibrator=v;
            long[] pattern={0,500,500};
            if(Build.VERSION.SDK_INT>=26)v.vibrate(VibrationEffect.createWaveform(pattern,0),new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build());
            else v.vibrate(pattern,0);
          }
        }
        woorijipRingHandler=new Handler(Looper.getMainLooper());
        woorijipRingRunnable=new Runnable(){public void run(){
          try{if(woorijipRingtone!=null&&!woorijipRingtone.isPlaying()&&mode==AudioManager.RINGER_MODE_NORMAL)woorijipRingtone.play();}catch(Exception ignored){}
          if(woorijipRingHandler!=null)woorijipRingHandler.postDelayed(this,4000);
        }};
        woorijipRingHandler.postDelayed(woorijipRingRunnable,4000);
        // 안전장치: 아무도 받지도 끄지도 않은 채 방치돼도 60초 뒤엔 자동으로 멈춘다.
        woorijipRingHandler.postDelayed(MainActivity::stopRingingStatic,60000);
      }catch(Exception e){android.util.Log.w("WoorijipCall","startRingingWith",e);}
    });
  }
  static void stopRingingStatic(){
    try{CallRingService.stopIfRunning();}catch(Throwable ignored){}
    try{if(woorijipRingtone!=null&&woorijipRingtone.isPlaying())woorijipRingtone.stop();}catch(Exception ignored){}
    woorijipRingtone=null;
    try{if(woorijipVibrator!=null)woorijipVibrator.cancel();}catch(Exception ignored){}
    woorijipVibrator=null;
    if(woorijipRingHandler!=null)woorijipRingHandler.removeCallbacksAndMessages(null);
    woorijipRingHandler=null;woorijipRingRunnable=null;
  }
  // v82: 블루투스/유선 이어폰이 연결돼 있으면 스피커폰으로 강제 전환하지 않고 외부 기기로 라우팅한다.
  static boolean hasExternalAudioDevice(AudioManager am){
    if(am==null)return false;
    try{
      if(Build.VERSION.SDK_INT<23)return false;
      AudioDeviceInfo[] devs=am.getDevices(AudioManager.GET_DEVICES_OUTPUTS);
      if(devs==null)return false;
      for(AudioDeviceInfo d:devs){
        if(d==null)continue;
        int t=d.getType();
        if(t==AudioDeviceInfo.TYPE_BLUETOOTH_SCO||t==AudioDeviceInfo.TYPE_BLUETOOTH_A2DP||t==AudioDeviceInfo.TYPE_BLE_HEADSET||t==AudioDeviceInfo.TYPE_BLE_SPEAKER||t==AudioDeviceInfo.TYPE_WIRED_HEADSET||t==AudioDeviceInfo.TYPE_WIRED_HEADPHONES||t==AudioDeviceInfo.TYPE_USB_HEADSET)return true;
      }
    }catch(Throwable ignored){}
    return false;
  }
  static void routeToExternalAudio(AudioManager am){
    if(am==null)return;
    try{am.setSpeakerphoneOn(false);}catch(Throwable ignored){}
    if(Build.VERSION.SDK_INT>=31){
      try{
        List<AudioDeviceInfo> comms=am.getAvailableCommunicationDevices();
        if(comms!=null){
          AudioDeviceInfo pick=null;
          for(AudioDeviceInfo d:comms){
            if(d==null)continue;
            int t=d.getType();
            if(t==AudioDeviceInfo.TYPE_BLUETOOTH_SCO||t==AudioDeviceInfo.TYPE_WIRED_HEADSET||t==AudioDeviceInfo.TYPE_USB_HEADSET||t==AudioDeviceInfo.TYPE_BLE_HEADSET||t==AudioDeviceInfo.TYPE_BLE_SPEAKER){pick=d;break;}
          }
          if(pick!=null)am.setCommunicationDevice(pick);
        }
      }catch(Throwable ignored){}
    }else{
      try{
        if(Build.VERSION.SDK_INT>=23){
          boolean sco=false;
          AudioDeviceInfo[] devs=am.getDevices(AudioManager.GET_DEVICES_OUTPUTS);
          if(devs!=null)for(AudioDeviceInfo d:devs){if(d!=null&&d.getType()==AudioDeviceInfo.TYPE_BLUETOOTH_SCO){sco=true;break;}}
          if(sco){am.startBluetoothSco();am.setBluetoothScoOn(true);}
        }
      }catch(Throwable ignored){}
    }
  }
  public class NativeBridge{
    @JavascriptInterface public String getFcmToken(){ return getSharedPreferences(PREF,0).getString("fcm_token","");}
    @JavascriptInterface public String getInsets(){
      final String[] out={""};final java.util.concurrent.CountDownLatch latch=new java.util.concurrent.CountDownLatch(1);
      runOnUiThread(()->{
        try{
          View decor=getWindow().getDecorView();
          androidx.core.view.WindowInsetsCompat w=androidx.core.view.ViewCompat.getRootWindowInsets(decor);
          View wv=getBridge()!=null?getBridge().getWebView():null;
          if(w!=null&&wv!=null){
            androidx.core.graphics.Insets b=w.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars()|androidx.core.view.WindowInsetsCompat.Type.displayCutout());
            int[] loc=new int[2];wv.getLocationInWindow(loc);
            int topOverlap=Math.max(0,b.top-loc[1]);
            int bottomOverlap=Math.max(0,(loc[1]+wv.getHeight())-(decor.getHeight()-b.bottom));
            float d=getResources().getDisplayMetrics().density;
            out[0]=(Math.round(topOverlap/d*10)/10f)+","+(Math.round(bottomOverlap/d*10)/10f);
          }
        }catch(Throwable e){android.util.Log.w("WoorijipInsets","getInsets",e);}
        latch.countDown();
      });
      try{latch.await(400,java.util.concurrent.TimeUnit.MILLISECONDS);}catch(Exception ignored){}
      return out[0];
    }
    @JavascriptInterface public void setDarkStatusIcons(final boolean dark){runOnUiThread(()->applySystemBarIcons(dark));}
    @JavascriptInterface public String getLocationLog(){return getSharedPreferences(PREF,0).getString("loc_last","");}
    @JavascriptInterface public String getPushLog(){String c=getSharedPreferences(PREF,0).getString("call_last","");return getSharedPreferences(PREF,0).getString("push_log","")+(c.isEmpty()?"":"\n\n최근 거절 신호\n"+c);}
    @JavascriptInterface public String getPendingPush(){return getSharedPreferences(PREF,0).getString("pending_push","");}
    @JavascriptInterface public void clearPendingPush(){getSharedPreferences(PREF,0).edit().remove("pending_push").apply();}
    @JavascriptInterface public void setLocationUser(String u){getSharedPreferences(PREF,0).edit().putString("user_name",u).putString("current_user",u).apply();}
    @JavascriptInterface public void startNativeLocation(){getSharedPreferences(PREF,0).edit().putBoolean("location_enabled",true).apply();try{ContextCompat.startForegroundService(MainActivity.this,new Intent(MainActivity.this,NativeLocationService.class));}catch(Exception e){android.util.Log.e("WoorijipNative","GPS start",e);}}
    @JavascriptInterface public void stopNativeLocation(){getSharedPreferences(PREF,0).edit().putBoolean("location_enabled",false).apply();try{stopService(new Intent(MainActivity.this,NativeLocationService.class));}catch(Exception ignored){}}
    @JavascriptInterface public void startRinging(){ startRingingWith(MainActivity.this); }
    @JavascriptInterface public void stopRinging(){ runOnUiThread(()->{stopRingingStatic();CallOverlay.hide();}); }
    @JavascriptInterface public boolean isExternalAudioConnected(){
      try{
        AudioManager am=(AudioManager)getSystemService(AUDIO_SERVICE);
        return hasExternalAudioDevice(am);
      }catch(Throwable e){return false;}
    }
    @JavascriptInterface public void initCallAudio(){
      runOnUiThread(()->{
        try{
          AudioManager am=(AudioManager)getSystemService(AUDIO_SERVICE);
          if(am==null)return;
          am.setMode(AudioManager.MODE_IN_COMMUNICATION);
          if(hasExternalAudioDevice(am)) routeToExternalAudio(am);
          else am.setSpeakerphoneOn(true);
        }catch(Exception e){android.util.Log.w("WoorijipCall","initCallAudio",e);}
      });
    }
    @JavascriptInterface public void setSpeakerOn(boolean on){
      runOnUiThread(()->{
        try{
          AudioManager am=(AudioManager)getSystemService(AUDIO_SERVICE);
          if(am==null)return;
          am.setMode(AudioManager.MODE_IN_COMMUNICATION);
          if(on){
            if(Build.VERSION.SDK_INT>=31){ try{am.clearCommunicationDevice();}catch(Throwable ignored){} }
            else { try{am.setBluetoothScoOn(false);am.stopBluetoothSco();}catch(Throwable ignored){} }
            am.setSpeakerphoneOn(true);
          }else{
            am.setSpeakerphoneOn(false);
            if(hasExternalAudioDevice(am)) routeToExternalAudio(am);
          }
        }catch(Exception e){android.util.Log.w("WoorijipCall","setSpeakerOn",e);}
      });
    }
    @JavascriptInterface public void resetCallAudio(){
      runOnUiThread(()->{
        try{
          AudioManager am=(AudioManager)getSystemService(AUDIO_SERVICE);
          if(am==null)return;
          try{am.setSpeakerphoneOn(false);}catch(Throwable ignored){}
          try{am.setBluetoothScoOn(false);}catch(Throwable ignored){}
          try{am.stopBluetoothSco();}catch(Throwable ignored){}
          if(Build.VERSION.SDK_INT>=31){ try{am.clearCommunicationDevice();}catch(Throwable ignored){} }
          try{am.setMode(AudioManager.MODE_NORMAL);}catch(Throwable ignored){}
        }catch(Exception e){android.util.Log.w("WoorijipCall","resetCallAudio",e);}
      });
    }
    @JavascriptInterface public void cancelVideoCallNotification(){
      runOnUiThread(()->{
        try{ CallOverlay.hide();androidx.core.app.NotificationManagerCompat.from(MainActivity.this).cancel(MyFirebaseService.VIDEO_CALL_NOTIF_ID); }
        catch(Exception e){ android.util.Log.w("WoorijipCall","cancelVideoCallNotification",e); }
      });
    }
  }
  /* v90: 채팅 동영상 압축 브리지(window.WanhuyulMedia) — JS가 50MB 초과 동영상 선택 시 호출 */
  static String whJsonStr(String s){ if(s==null)return ""; StringBuilder b=new StringBuilder(); for(int i=0;i<s.length();i++){char c=s.charAt(i); if(c=='"'||c=='\\')b.append('\\').append(c); else if(c=='\n')b.append("\\n"); else if(c=='\r')b.append("\\r"); else if(c<0x20)b.append(' '); else b.append(c);} return b.toString(); }
  public class MediaBridge{
    @JavascriptInterface public String getInfo(){
      return "{\"available\":true,\"hasPickedUri\":"+(pickedMediaUri!=null)+",\"pickedName\":\""+whJsonStr(pickedMediaName)+"\",\"pickedSize\":"+pickedMediaSize+",\"pickedType\":\""+whJsonStr(pickedMediaMime)+"\"}";
    }
    @JavascriptInterface public String startCompress(long maxBytes){
      try{
        if(pickedMediaUri==null)return "{\"ok\":false,\"error\":\"no_file\"}";
        long limit=maxBytes>0?maxBytes:(48L*1024L*1024L);
        String err=VideoCompressor.start(MainActivity.this,pickedMediaUri,limit,getCacheDir());
        if(err!=null)return "{\"ok\":false,\"error\":\""+whJsonStr(err)+"\"}";
        return "{\"ok\":true}";
      }catch(Throwable t){android.util.Log.w("WoorijipVideo","startCompress",t);return "{\"ok\":false,\"error\":\"start_failed\"}";}
    }
    @JavascriptInterface public String getCompressStatus(){ return VideoCompressor.statusJson(); }
    @JavascriptInterface public String readResultChunk(int offset,int length){ return VideoCompressor.readChunk(offset,length); }
    @JavascriptInterface public void clearResult(){ VideoCompressor.clearResult(); }
    @JavascriptInterface public void cancelCompress(){ VideoCompressor.cancel(); }
    /* v92: 압축 결과를 WebView로 복사하지 않고 네이티브에서 Supabase Storage로 직접 스트리밍 업로드 */
    @JavascriptInterface public String startUpload(String url,String anonKey,String contentType){
      try{ return VideoCompressor.startUpload(url,anonKey,contentType); }
      catch(Throwable t){android.util.Log.w("WoorijipVideo","startUpload",t);return "{\"ok\":false,\"error\":\"start_failed\"}";}
    }
    @JavascriptInterface public String getUploadStatus(){ return VideoCompressor.uploadStatusJson(); }
    @JavascriptInterface public void cancelUpload(){ VideoCompressor.cancelUpload(); }
  }
  void deliverPendingPush(){
    try{
      WebView v=getBridge().getWebView();if(v==null)return;
      String js="(function(){try{var r=window.WoorijipNative&&window.WoorijipNative.getPendingPush&&window.WoorijipNative.getPendingPush();if(!r)return false;var d=JSON.parse(r);var age=d.sentTime?(Date.now()-Number(d.sentTime)):0;if(d.type==='video'&&d.from&&d.sentTime&&age>45000){window.WoorijipNative.clearPendingPush();if(window.WoorijipNative.cancelVideoCallNotification)window.WoorijipNative.cancelVideoCallNotification();console.log('[v62] stale video push ignored, age(ms)=',age);return true;}if(d.type==='video'&&d.from&&typeof window.verifyAndShowIncomingVideo==='function'){window.WoorijipNative.clearPendingPush();window.verifyAndShowIncomingVideo(d);console.log('[v62] verify incoming video',d.from);return true;}return false;}catch(e){console.warn('[v30] immediate push',e);return false;}})();";
      v.post(()->v.evaluateJavascript(js,null));
    }catch(Exception e){android.util.Log.w("WoorijipNative","deliverPendingPush",e);}
  }
  void scheduleImmediatePushDelivery(){
    final Handler h=new Handler(Looper.getMainLooper());final long end=System.currentTimeMillis()+20000;
    Runnable r=new Runnable(){public void run(){deliverPendingPush();if(System.currentTimeMillis()<end)h.postDelayed(this,250);}};h.post(r);
  }
  @Override public void onCreate(Bundle b){super.onCreate(b);requestPermissionsNow();WebView w=null;try{w=getBridge().getWebView();}catch(Exception e){}if(w!=null){WebSettings st=w.getSettings();st.setJavaScriptEnabled(true);st.setDomStorageEnabled(true);st.setDatabaseEnabled(true);st.setGeolocationEnabled(true);st.setMediaPlaybackRequiresUserGesture(false);st.setAllowFileAccess(true);w.setWebChromeClient(new WebChromeClient(){
    @Override public void onGeolocationPermissionsShowPrompt(String origin,GeolocationPermissions.Callback cb){if(ContextCompat.checkSelfPermission(MainActivity.this,Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED||ContextCompat.checkSelfPermission(MainActivity.this,Manifest.permission.ACCESS_COARSE_LOCATION)==PackageManager.PERMISSION_GRANTED)cb.invoke(origin,true,false);else{pendingGeoOrigin=origin;pendingGeoCallback=cb;ActivityCompat.requestPermissions(MainActivity.this,new String[]{Manifest.permission.ACCESS_FINE_LOCATION,Manifest.permission.ACCESS_COARSE_LOCATION},PERM+2);}}
    @Override public void onPermissionRequest(PermissionRequest r){runOnUiThread(()->handleWebPermission(r));}
    @Override public boolean onShowFileChooser(WebView view,ValueCallback<Uri[]> callback,FileChooserParams params){
      if(pendingFileCallback!=null)pendingFileCallback.onReceiveValue(null);
      pendingFileCallback=callback;
      try{
        Intent i=new Intent(Intent.ACTION_OPEN_DOCUMENT);
        i.addCategory(Intent.CATEGORY_OPENABLE);
        /* v90: 사진과 동영상을 함께 고를 수 있도록 허용 MIME 목록을 EXTRA_MIME_TYPES 로 넘긴다 */
        String[] types=params.getAcceptTypes();
        ArrayList<String> mimes=new ArrayList<>();
        if(types!=null){for(String t:types){if(t==null)continue;for(String part:t.split(",")){String q=part.trim();if(!q.isEmpty()&&!mimes.contains(q))mimes.add(q);}}}
        if(mimes.isEmpty())mimes.add("image/*");
        if(mimes.size()==1)i.setType(mimes.get(0));
        else{i.setType("*/*");i.putExtra(Intent.EXTRA_MIME_TYPES,mimes.toArray(new String[0]));}
        i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        i.putExtra(Intent.EXTRA_ALLOW_MULTIPLE,false);
        startActivityForResult(i,FILE_PICKER);
        return true;
      }catch(Exception e){android.util.Log.e("WoorijipNative","file chooser",e);pendingFileCallback=null;return false;}
    }
    /* v90: WebView 안 <video> 전체화면 재생 */
    @Override public void onShowCustomView(View view,CustomViewCallback cb){
      if(videoFullscreenView!=null){try{cb.onCustomViewHidden();}catch(Exception ignored){}return;}
      videoFullscreenView=view;videoFullscreenCallback=cb;
      try{
        ViewGroup decor=(ViewGroup)getWindow().getDecorView();
        if(videoFullscreenContainer==null)videoFullscreenContainer=new FrameLayout(MainActivity.this);
        videoFullscreenContainer.setBackgroundColor(0xFF000000);
        videoFullscreenContainer.addView(view,new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.MATCH_PARENT));
        decor.addView(videoFullscreenContainer,new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.MATCH_PARENT));
        WebView wv=getBridge()!=null?getBridge().getWebView():null;if(wv!=null)wv.setVisibility(View.GONE);
        androidx.core.view.WindowInsetsControllerCompat c=androidx.core.view.WindowCompat.getInsetsController(getWindow(),decor);
        if(c!=null){c.setSystemBarsBehavior(androidx.core.view.WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);c.hide(androidx.core.view.WindowInsetsCompat.Type.systemBars());}
      }catch(Throwable t){android.util.Log.w("WoorijipVideo","fullscreen show",t);}
    }
    @Override public void onHideCustomView(){ exitVideoFullscreen(); }
  });w.addJavascriptInterface(new NativeBridge(),"WoorijipNative");w.addJavascriptInterface(new MediaBridge(),"WanhuyulMedia");
  }
    try{androidx.core.view.ViewCompat.setOnApplyWindowInsetsListener(getBridge().getWebView(),(v,insets)->{/* v83: systemBars()만 패딩(ime()는 adjustResize가 처리) */androidx.core.graphics.Insets sys=insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars());v.setPadding(v.getPaddingLeft(),sys.top,v.getPaddingRight(),sys.bottom);return insets;});}catch(Exception ignored){}
    locationReceiver=new BroadcastReceiver(){@Override public void onReceive(Context c,Intent i){if(!"com.woorijip.family.LOCATION_UPDATE".equals(i.getAction()))return;double lat=i.getDoubleExtra("latitude",0),lng=i.getDoubleExtra("longitude",0);float acc=i.getFloatExtra("accuracy",0);try{WebView v=getBridge().getWebView();if(v!=null){String js=String.format(java.util.Locale.US,"try{if(window.handleNativeLocation)window.handleNativeLocation(%f,%f,%f);window.dispatchEvent(new CustomEvent('native-location-update',{detail:{latitude:%f,longitude:%f,accuracy:%f}}));}catch(e){}",lat,lng,acc,lat,lng,acc);v.post(()->v.evaluateJavascript(js,null));}}catch(Exception e){}}};
    try{if(Build.VERSION.SDK_INT>=33)registerReceiver(locationReceiver,new IntentFilter("com.woorijip.family.LOCATION_UPDATE"),Context.RECEIVER_NOT_EXPORTED);else registerReceiver(locationReceiver,new IntentFilter("com.woorijip.family.LOCATION_UPDATE"));}catch(Exception e){}
    try{FirebaseMessaging.getInstance().getToken().addOnSuccessListener(t->getSharedPreferences(PREF,0).edit().putString("fcm_token",t).apply());}catch(Exception e){}handlePushIntent(getIntent());applyCallScreenFlags(getIntent());installBackHandler();applySystemBarIcons(true);scheduleImmediatePushDelivery();}
  void handleWebPermission(PermissionRequest r){boolean cam=false,mic=false;for(String x:r.getResources()){if(PermissionRequest.RESOURCE_VIDEO_CAPTURE.equals(x))cam=true;if(PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(x))mic=true;}boolean co=!cam||ContextCompat.checkSelfPermission(this,Manifest.permission.CAMERA)==PackageManager.PERMISSION_GRANTED;boolean mo=!mic||ContextCompat.checkSelfPermission(this,Manifest.permission.RECORD_AUDIO)==PackageManager.PERMISSION_GRANTED;if(co&&mo){try{r.grant(r.getResources());}catch(Exception e){try{r.deny();}catch(Exception ignored){}}return;}pendingWebPermission=r;java.util.ArrayList<String>p=new java.util.ArrayList<>();if(cam&&!co)p.add(Manifest.permission.CAMERA);if(mic&&!mo)p.add(Manifest.permission.RECORD_AUDIO);if(!p.isEmpty())ActivityCompat.requestPermissions(this,p.toArray(new String[0]),PERM+3);else try{r.deny();}catch(Exception ignored){}}
  @Override protected void onActivityResult(int requestCode,int resultCode,Intent data){
    if(requestCode==FILE_PICKER&&pendingFileCallback!=null){
      Uri[] result=null;
      if(resultCode==RESULT_OK&&data!=null){
        Uri u=data.getData();
        if(u!=null)result=new Uri[]{u};
        else if(data.getClipData()!=null&&data.getClipData().getItemCount()>0)result=new Uri[]{data.getClipData().getItemAt(0).getUri()};
      }
      if(result!=null&&result.length>0){ try{ rememberPickedMedia(result[0]); }catch(Exception ignored){} }
      pendingFileCallback.onReceiveValue(result);pendingFileCallback=null;return;
    }
    super.onActivityResult(requestCode,resultCode,data);
  }
  @Override public void onRequestPermissionsResult(int rc,@NonNull String[] ps,@NonNull int[] rs){super.onRequestPermissionsResult(rc,ps,rs);if(rc==PERM+3&&pendingWebPermission!=null){boolean ok=ContextCompat.checkSelfPermission(this,Manifest.permission.CAMERA)==PackageManager.PERMISSION_GRANTED&&ContextCompat.checkSelfPermission(this,Manifest.permission.RECORD_AUDIO)==PackageManager.PERMISSION_GRANTED;try{if(ok)pendingWebPermission.grant(pendingWebPermission.getResources());else pendingWebPermission.deny();}catch(Exception ignored){}pendingWebPermission=null;}if(rc==PERM+2&&pendingGeoCallback!=null){boolean ok=ContextCompat.checkSelfPermission(this,Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED||ContextCompat.checkSelfPermission(this,Manifest.permission.ACCESS_COARSE_LOCATION)==PackageManager.PERMISSION_GRANTED;try{pendingGeoCallback.invoke(pendingGeoOrigin,ok,false);}catch(Exception ignored){}pendingGeoCallback=null;pendingGeoOrigin=null;}try{if((rc==PERM||rc==PERM+1||rc==PERM+2)&& (ContextCompat.checkSelfPermission(this,Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED||ContextCompat.checkSelfPermission(this,Manifest.permission.ACCESS_COARSE_LOCATION)==PackageManager.PERMISSION_GRANTED)){if(getSharedPreferences(PREF,0).getBoolean("location_enabled",false)){ContextCompat.startForegroundService(this,new Intent(this,NativeLocationService.class));}}}catch(Exception e){android.util.Log.w("WoorijipGPS","restart after permission",e);}}
  /* v90: 파일 선택창에서 고른 Uri 기억(50MB 초과 동영상 네이티브 압축용) */
  void rememberPickedMedia(Uri uri){
    pickedMediaUri=uri;pickedMediaName="";pickedMediaMime="";pickedMediaSize=0;
    try{ String mime=getContentResolver().getType(uri); if(mime!=null)pickedMediaMime=mime; }catch(Exception ignored){}
    try{
      Cursor c=getContentResolver().query(uri,null,null,null,null);
      if(c!=null){ try{ if(c.moveToFirst()){ int ni=c.getColumnIndex(OpenableColumns.DISPLAY_NAME); if(ni>=0)pickedMediaName=c.getString(ni); int si=c.getColumnIndex(OpenableColumns.SIZE); if(si>=0&&!c.isNull(si))pickedMediaSize=c.getLong(si); } }finally{ c.close(); } }
    }catch(Exception ignored){}
    if(pickedMediaName==null)pickedMediaName="";
    if(pickedMediaName.isEmpty()){ try{ String last=uri.getLastPathSegment(); if(last!=null)pickedMediaName=last; }catch(Exception ignored){} }
  }
  /* v90: 전체화면 동영상 닫기(뒤로가기 포함) */
  void exitVideoFullscreen(){
    try{ if(videoFullscreenContainer!=null){ videoFullscreenContainer.removeAllViews(); ViewGroup p=(ViewGroup)videoFullscreenContainer.getParent(); if(p!=null)p.removeView(videoFullscreenContainer); } }catch(Throwable ignored){}
    videoFullscreenView=null;
    try{ WebView wv=getBridge()!=null?getBridge().getWebView():null; if(wv!=null)wv.setVisibility(View.VISIBLE); }catch(Throwable ignored){}
    try{ androidx.core.view.WindowInsetsControllerCompat c=androidx.core.view.WindowCompat.getInsetsController(getWindow(),getWindow().getDecorView()); if(c!=null)c.show(androidx.core.view.WindowInsetsCompat.Type.systemBars()); }catch(Throwable ignored){}
    WebChromeClient.CustomViewCallback cb=videoFullscreenCallback; videoFullscreenCallback=null;
    if(cb!=null){ try{ cb.onCustomViewHidden(); }catch(Throwable ignored){} }
  }
  @Override public void onDestroy(){try{if(videoFullscreenView!=null)exitVideoFullscreen();}catch(Exception ignored){}try{if(pendingFileCallback!=null)pendingFileCallback.onReceiveValue(null);}catch(Exception ignored){}pendingFileCallback=null;try{if(locationReceiver!=null)unregisterReceiver(locationReceiver);}catch(Exception ignored){}try{stopRingingStatic();}catch(Exception ignored){}super.onDestroy();}
  @Override protected void onNewIntent(Intent i){super.onNewIntent(i);setIntent(i);handlePushIntent(i);applyCallScreenFlags(i);scheduleImmediatePushDelivery();}
  void handlePushIntent(Intent i){if(i==null||i.getExtras()==null)return;Bundle e=i.getExtras();String type=e.getString("type");if(type==null)return;if("accept".equals(e.getString("action"))){try{stopRingingStatic();}catch(Exception ignored){}try{androidx.core.app.NotificationManagerCompat.from(this).cancel(MyFirebaseService.VIDEO_CALL_NOTIF_ID);}catch(Exception ignored){}}try{org.json.JSONObject o=new org.json.JSONObject();for(String k:e.keySet()){Object v=e.get(k);if(v!=null)o.put(k,v.toString());}getSharedPreferences(PREF,0).edit().putString("pending_push",o.toString()).apply();}catch(Exception ignored){}}
  // v60: 영상통화 알림으로 앱이 열릴 때만 잠금화면 위에 띄우고 화면을 켠다.
  void applyCallScreenFlags(Intent i){
    try{
      boolean video=i!=null&&"video".equals(i.getStringExtra("type"));
      if(Build.VERSION.SDK_INT>=27){setShowWhenLocked(video);setTurnScreenOn(video);}
      else if(video){getWindow().addFlags(android.view.WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED|android.view.WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON);}
    }catch(Exception e){android.util.Log.w("WoorijipCall","applyCallScreenFlags",e);}
  }
  // v63: 뒤로가기 한 번 = 앱 홈 화면, 홈에서 한 번 더 = 앱 밖으로(백그라운드로). 화면 판단은 웹(window.__woorijipBack)이 한다.
  void installBackHandler(){
    try{
      getOnBackPressedDispatcher().addCallback(this,new androidx.activity.OnBackPressedCallback(true){
        @Override public void handleOnBackPressed(){
          try{
            if(videoFullscreenView!=null){runOnUiThread(()->exitVideoFullscreen());return;}
            if(getBridge()==null||getBridge().getWebView()==null){moveTaskToBack(true);return;}
            getBridge().getWebView().evaluateJavascript("(function(){try{return window.__woorijipBack?window.__woorijipBack():'exit';}catch(e){return 'exit';}})()",value->{
              if(value!=null&&value.contains("handled"))return;
              moveTaskToBack(true);
            });
          }catch(Exception e){moveTaskToBack(true);}
        }
      });
    }catch(Exception e){android.util.Log.w("WoorijipBack","installBackHandler",e);}
  }
  // v66: 앱 화면이 밝은 배경이라 상태바/하단바 아이콘을 검정색으로(영상통화 중에는 JS가 흰색으로 바꿔 준다).
  void applySystemBarIcons(boolean dark){
    try{
      androidx.core.view.WindowInsetsControllerCompat c=androidx.core.view.WindowCompat.getInsetsController(getWindow(),getWindow().getDecorView());
      if(c!=null){c.setAppearanceLightStatusBars(dark);c.setAppearanceLightNavigationBars(dark);}
    }catch(Throwable e){android.util.Log.w("WoorijipInsets","applySystemBarIcons",e);}
  }
  static volatile boolean inForeground=false;
  // v80: 포그라운드 액티비티 수 추적 — 시간대별 아이콘 전환은 앱이 백그라운드일 때만 한다(포그라운드에서 alias를 끄면 프로세스가 종료될 수 있음).
  static volatile int startedActivities=0;
  public static boolean isAppForeground(){return startedActivities>0;}
  @Override public void onStart(){super.onStart();startedActivities++;try{IconSwitcher.ensureScheduled(this);}catch(Throwable e){android.util.Log.w("WoorijipIcon","onStart",e);}}
  @Override public void onStop(){super.onStop();try{if(startedActivities>0)startedActivities--;if(startedActivities==0)IconSwitcher.onAppBackgrounded(this);}catch(Throwable e){android.util.Log.w("WoorijipIcon","onStop",e);}}
  @Override public void onResume(){super.onResume();inForeground=true;try{CallOverlay.hide();}catch(Exception ignored){}if(permChainStarted&&permPrompts>0&&permPrompts<4)new Handler(Looper.getMainLooper()).postDelayed(this::permStep,1200);}
  @Override public void onPause(){inForeground=false;super.onPause();}
  // v64: 앱이 꺼진 상태에서도 통화 알림/위치 공유가 동작하려면 알림 허용 + '다른 앱 위에 표시' + '배터리 제한 없음' 이 필요하다.
  // 앱을 연 지 두 번째부터, 허용될 때까지 설정 화면으로 한 가지씩 안내한다. (설정에서 돌아오면 다음 항목으로 이어짐, 한 번 실행에 최대 4번)
  int permPrompts=0;boolean permChainStarted=false;
  void askCallPermissions(){
    try{
      final android.content.SharedPreferences sp=getSharedPreferences(PREF,0);
      final int launches=sp.getInt("launch_count",0)+1;sp.edit().putInt("launch_count",launches).apply();
      if(launches<2)return;
      permChainStarted=true;
      new Handler(Looper.getMainLooper()).postDelayed(this::permStep,6000);
    }catch(Exception e){android.util.Log.w("WoorijipCall","askCallPermissions",e);}
  }
  void permStep(){
    try{
      if(permPrompts>=4)return;
      final android.content.SharedPreferences sp=getSharedPreferences(PREF,0);
      if(!androidx.core.app.NotificationManagerCompat.from(this).areNotificationsEnabled()&&Build.VERSION.SDK_INT>=26){
        permPrompts++;
        android.widget.Toast.makeText(this,"영상통화·메시지 알림을 보려면 '알림'을 허용해 주세요",android.widget.Toast.LENGTH_LONG).show();
        startActivity(new Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(android.provider.Settings.EXTRA_APP_PACKAGE,getPackageName()));
        return;
      }
      if(Build.VERSION.SDK_INT>=23&&!android.provider.Settings.canDrawOverlays(this)){
        permPrompts++;
        android.widget.Toast.makeText(this,"앱이 꺼져 있어도 영상통화 받기/거절 창이 뜨도록 '다른 앱 위에 표시'를 허용해 주세요",android.widget.Toast.LENGTH_LONG).show();
        startActivity(new Intent(android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,Uri.parse("package:"+getPackageName())));
        return;
      }
      if(Build.VERSION.SDK_INT>=23){
        android.os.PowerManager pm=(android.os.PowerManager)getSystemService(POWER_SERVICE);
        if(pm!=null&&!pm.isIgnoringBatteryOptimizations(getPackageName())){
          permPrompts++;
          android.widget.Toast.makeText(this,"앱이 꺼져 있어도 위치 공유·통화가 끊기지 않도록 '제한 없음(배터리 최적화 제외)'을 허용해 주세요",android.widget.Toast.LENGTH_LONG).show();
          startActivity(new Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,Uri.parse("package:"+getPackageName())));
          return;
        }
      }
      if(Build.VERSION.SDK_INT>=34){
        NotificationManager nm=(NotificationManager)getSystemService(NOTIFICATION_SERVICE);
        if(nm!=null&&!nm.canUseFullScreenIntent()&&!sp.getBoolean("fsi_prompted",false)){
          sp.edit().putBoolean("fsi_prompted",true).apply();permPrompts++;
          startActivity(new Intent(android.provider.Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,Uri.parse("package:"+getPackageName())));
        }
      }
    }catch(Exception e){android.util.Log.w("WoorijipCall","permStep",e);}
  }
  void requestPermissionsNow(){askCallPermissions();java.util.ArrayList<String>l=new java.util.ArrayList<>();String[]p={Manifest.permission.ACCESS_FINE_LOCATION,Manifest.permission.ACCESS_COARSE_LOCATION,Manifest.permission.CAMERA,Manifest.permission.RECORD_AUDIO};for(String x:p)if(ContextCompat.checkSelfPermission(this,x)!=PackageManager.PERMISSION_GRANTED)l.add(x);if(Build.VERSION.SDK_INT>=33&&ContextCompat.checkSelfPermission(this,Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED)l.add(Manifest.permission.POST_NOTIFICATIONS);if(!l.isEmpty())try{ActivityCompat.requestPermissions(this,l.toArray(new String[0]),PERM);}catch(Exception ignored){}if(Build.VERSION.SDK_INT>=30&&ContextCompat.checkSelfPermission(this,Manifest.permission.ACCESS_BACKGROUND_LOCATION)!=PackageManager.PERMISSION_GRANTED)new Handler(Looper.getMainLooper()).postDelayed(()->{try{if(ContextCompat.checkSelfPermission(this,Manifest.permission.ACCESS_BACKGROUND_LOCATION)!=PackageManager.PERMISSION_GRANTED)ActivityCompat.requestPermissions(this,new String[]{Manifest.permission.ACCESS_BACKGROUND_LOCATION},PERM+1);}catch(Exception ignored){}},4000);}
}
EOF2

cat > android/app/src/main/java/com/woorijip/family/VideoCompressor.java <<'EOF2'
package com.woorijip.family;

import android.content.Context;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import androidx.annotation.OptIn;
import androidx.media3.common.Effect;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.effect.Presentation;
import androidx.media3.transformer.AudioEncoderSettings;
import androidx.media3.transformer.Composition;
import androidx.media3.transformer.DefaultEncoderFactory;
import androidx.media3.transformer.EditedMediaItem;
import androidx.media3.transformer.EditedMediaItemSequence;
import androidx.media3.transformer.Effects;
import androidx.media3.transformer.ExportException;
import androidx.media3.transformer.ExportResult;
import androidx.media3.transformer.ProgressHolder;
import androidx.media3.transformer.Transformer;
import androidx.media3.transformer.VideoEncoderSettings;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.Collections;

/**
 * 완후율 v9.2 — 채팅 동영상 자동 압축 + 네이티브 직접 업로드(Media3 Transformer 1.8.1).
 *
 * 50MB를 넘는 동영상을 48MB(기본) 이하 MP4(H.264 + AAC)로 줄인다.
 *  1) 길이와 원본 해상도를 보고 필요한 총 비트레이트를 계산해 720p(긴 변 1280) → 480p(854) → 360p(640) → 240p(480) 순서로 시도
 *  2) 결과 파일이 목표 용량보다 크면 다음(더 낮은) 화질로 다시 시도
 *  3) 가장 낮은 화질로도 목표를 넘으면 error="too_long"
 *
 * v92 변경:
 *  - 진행률: 회차별 고정 분할(80/4=20%) 대신 "현재 시도 기준 0~95%"로 차오르고, attempt/totalAttempts/quality 를 함께 내려준다.
 *  - 안정화: DefaultEncoderFactory setEnableFallback(true), HDR→SDR 톤매핑(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL).
 *  - 워치독: 90초(마무리 먹싱 구간 ph.progress>=95 는 180초) 동안 진행이 변하지 않으면 취소하고 다음 화질로 재시도,
 *            마지막 회차면 error="stalled" 로 실패 처리. 임시 파일(wh_video_try_*)은 완료·실패·취소·시작 시 정리.
 *  - 직접 업로드: startUpload(url, anonKey, contentType) 로 resultFile 을 HttpURLConnection POST 스트리밍 전송,
 *                 uploadPercent(0~100)·uploadUrl(public URL) 갱신, 성공/실패/취소 시 resultFile 자동 삭제.
 * JS(웹뷰)는 startCompress() → getCompressStatus() 폴링 → startUpload() → getUploadStatus() 폴링.
 * (구버전 호환: readResultChunk() 로 결과(Blob)를 받아 올리는 경로도 남아 있다.)
 */
@OptIn(markerClass = UnstableApi.class)
public final class VideoCompressor {

  public static final String PHASE_IDLE = "idle";
  public static final String PHASE_RUNNING = "running";
  public static final String PHASE_DONE = "done";
  public static final String PHASE_ERROR = "error";

  private static final Handler MAIN = new Handler(Looper.getMainLooper());
  /* 긴 변 기준 화질 프로필: 720p / 480p / 360p / 240p */
  private static final int[] PROFILE_LONG_SIDE = {1280, 854, 640, 480};
  private static final String[] PROFILE_LABEL = {"720p", "480p", "360p", "240p"};
  private static final int[] PROFILE_MAX_BPS = {2500000, 1400000, 800000, 450000};
  private static final int[] PROFILE_MIN_BPS = {700000, 350000, 200000, 100000};

  /* v92: 진행률 상한(현재 시도 기준)과 멈춤 감지 시간 */
  private static final int PERCENT_CAP = 95;
  private static final long STALL_BASE_MS = 90000L;
  private static final long STALL_MUX_MS = 180000L;

  private static String phase = PHASE_IDLE;
  private static int percent = 0;
  private static int attempt = 0;
  private static int totalAttempts = 0;
  private static String quality = "";
  private static String error = "";
  private static String message = "";
  private static File resultFile = null;
  private static File currentOutFile = null;
  private static Transformer currentTransformer = null;
  private static int workToken = 0;

  /* v92: 네이티브 직접 업로드 상태 */
  private static String uploadPhase = "idle";
  private static int uploadPercent = 0;
  private static String uploadError = "";
  private static String uploadMessage = "";
  private static String uploadUrl = "";
  private static long uploadBytesSent = 0;
  private static long uploadTotal = 0;
  private static int uploadToken = 0;
  private static HttpURLConnection currentUploadConn = null;

  private VideoCompressor() {}

  private static final class UploadCancelled extends Exception {
    UploadCancelled() { super("cancelled"); }
  }

  private static final class Job {
    final Context ctx;
    final Uri uri;
    final int dw;
    final int dh;
    final boolean hasAudio;
    final double durationSec;
    final long maxBytes;
    final File cacheDir;
    final int audioBps;
    final double videoBudgetBps;
    final int[] attempts;
    final int totalAttempts;
    Job(Context ctx, Uri uri, int dw, int dh, boolean hasAudio, double durationSec, long maxBytes, File cacheDir) {
      this.ctx = ctx; this.uri = uri; this.dw = dw; this.dh = dh; this.hasAudio = hasAudio;
      this.durationSec = durationSec; this.maxBytes = maxBytes; this.cacheDir = cacheDir;
      double dur = Math.max(durationSec, 0.5);
      double totalBudget = maxBytes * 8.0 / dur * 0.82; /* mux 오버헤드·VBR 편차를 감안한 18% 여유 */
      int ab = hasAudio ? (totalBudget >= 400000 ? 96000 : 48000) : 0;
      this.audioBps = ab;
      this.videoBudgetBps = totalBudget - ab;
      int first = PROFILE_LONG_SIDE.length - 1;
      for (int i = 0; i < PROFILE_LONG_SIDE.length; i++) {
        if (this.videoBudgetBps >= PROFILE_MIN_BPS[i]) { first = i; break; }
      }
      int n = PROFILE_LONG_SIDE.length - first;
      this.attempts = new int[n];
      for (int k = 0; k < n; k++) this.attempts[k] = first + k;
      this.totalAttempts = n;
    }
  }

  private static String esc(String v) {
    if (v == null) return "";
    StringBuilder b = new StringBuilder();
    for (int i = 0; i < v.length(); i++) {
      char c = v.charAt(i);
      if (c == '"' || c == '\\') b.append('\\').append(c);
      else if (c == '\n') b.append("\\n");
      else if (c == '\r') b.append("\\r");
      else if (c < 0x20) b.append(' ');
      else b.append(c);
    }
    return b.toString();
  }

  /** 작업 디렉터리의 임시 파일(wh_video_try_*)을 정리한다. keep 은 남긴다. */
  private static void cleanupStaleFiles(File dir, File keep) {
    try {
      if (dir == null) return;
      File[] files = dir.listFiles();
      if (files == null) return;
      for (File f : files) {
        if (f == null || !f.isFile()) continue;
        String n = f.getName();
        if (!n.startsWith("wh_video_try_")) continue;
        if (keep != null && n.equals(keep.getName())) continue;
        try { f.delete(); } catch (Throwable ignored) {}
      }
    } catch (Throwable ignored) {}
  }

  /** JS 브리지 스레드에서 호출. null 이면 시작 성공, 아니면 오류 코드. */
  public static synchronized String start(final Context ctx0, final Uri uri, final long maxBytes, final File cacheDir) {
    if (PHASE_RUNNING.equals(phase)) return "busy";
    if ("uploading".equals(uploadPhase)) return "uploading";
    phase = PHASE_RUNNING;
    percent = 0;
    attempt = 0;
    totalAttempts = 0;
    quality = "";
    error = "";
    message = "";
    resultFile = null;
    currentOutFile = null;
    workToken++;
    final int token = workToken;
    final Context ctx = ctx0.getApplicationContext();
    final long limit = maxBytes > 0 ? maxBytes : (48L * 1024L * 1024L);
    cleanupStaleFiles(cacheDir, null);
    MAIN.post(new Runnable() { @Override public void run() { startOnMain(ctx, uri, limit, cacheDir, token); } });
    return null;
  }

  public static synchronized String statusJson() {
    long bytes = 0;
    try { if (resultFile != null && resultFile.exists()) bytes = resultFile.length(); } catch (Throwable ignored) {}
    return "{\"phase\":\"" + phase + "\",\"percent\":" + percent + ",\"ok\":" + PHASE_DONE.equals(phase)
        + ",\"bytes\":" + bytes + ",\"error\":\"" + esc(error) + "\",\"message\":\"" + esc(message)
        + "\",\"attempt\":" + attempt + ",\"totalAttempts\":" + totalAttempts + ",\"quality\":\"" + esc(quality) + "\"}";
  }

  /** 압축 결과 파일을 offset 부터 length 바이트 Base64(NO_WRAP)로 읽는다. (구버전 JS 호환용 폴백) */
  public static String readChunk(int offset, int length) {
    try {
      File f = resultFile;
      if (f == null || !f.exists()) return "";
      long len = f.length();
      if (offset < 0) offset = 0;
      if (length <= 0) length = 0;
      if (length > 4 * 1024 * 1024) length = 4 * 1024 * 1024;
      if (offset >= len) return "";
      int toRead = (int) Math.min((long) length, len - offset);
      byte[] buf = new byte[toRead];
      RandomAccessFile raf = new RandomAccessFile(f, "r");
      int read = 0;
      try {
        raf.seek(offset);
        while (read < toRead) {
          int n = raf.read(buf, read, toRead - read);
          if (n < 0) break;
          read += n;
        }
      } finally {
        try { raf.close(); } catch (Throwable ignored) {}
      }
      if (read < toRead) buf = java.util.Arrays.copyOf(buf, read);
      return Base64.encodeToString(buf, Base64.NO_WRAP);
    } catch (Throwable t) {
      android.util.Log.w("WoorijipVideo", "readChunk", t);
      return "";
    }
  }

  public static synchronized void clearResult() {
    try { if (resultFile != null) resultFile.delete(); } catch (Throwable ignored) {}
    resultFile = null;
    percent = 0;
    if (PHASE_DONE.equals(phase)) phase = PHASE_IDLE;
    if (!"uploading".equals(uploadPhase)) {
      uploadPhase = "idle"; uploadPercent = 0; uploadError = ""; uploadMessage = ""; uploadUrl = "";
      uploadBytesSent = 0; uploadTotal = 0;
    }
  }

  public static synchronized void cancel() {
    workToken++;
    phase = PHASE_ERROR;
    percent = 0;
    error = "cancelled";
    message = "동영상 압축을 멈췄어요.";
    Transformer t = currentTransformer;
    currentTransformer = null;
    try { if (t != null) t.cancel(); } catch (Throwable ignored) {}
    File tmp = currentOutFile;
    currentOutFile = null;
    try { if (tmp != null) tmp.delete(); } catch (Throwable ignored) {}
    try { if (resultFile != null) { resultFile.delete(); resultFile = null; } } catch (Throwable ignored) {}
    if ("uploading".equals(uploadPhase)) cancelUploadLocked();
  }

  /* ------------------------------------------------------------ main thread */

  private static void startOnMain(Context ctx, Uri uri, long maxBytes, File cacheDir, int token) {
    MediaMetadataRetriever r = new MediaMetadataRetriever();
    try {
      r.setDataSource(ctx, uri);
      String d = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION);
      String w = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH);
      String h = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT);
      String rot = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION);
      boolean hasAudio = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) != null;
      long durMs = d != null ? Long.parseLong(d) : 0L;
      int sw = w != null ? Integer.parseInt(w) : 0;
      int sh = h != null ? Integer.parseInt(h) : 0;
      int rotation = rot != null ? Integer.parseInt(rot) : 0;
      if (sw <= 0 || sh <= 0 || durMs <= 0) { fail(token, "no_video"); return; }
      int dw = (rotation == 90 || rotation == 270) ? sh : sw;
      int dh = (rotation == 90 || rotation == 270) ? sw : sh;
      Job job = new Job(ctx, uri, dw, dh, hasAudio, durMs / 1000.0, maxBytes, cacheDir);
      runAttempt(job, 0, token);
    } catch (Throwable t) {
      android.util.Log.w("WoorijipVideo", "probe", t);
      fail(token, "probe_failed");
    } finally {
      try { r.release(); } catch (Throwable ignored) {}
    }
  }

  private static int even(int v) {
    int x = v - (v % 2);
    return x < 16 ? 16 : x;
  }

  private static void runAttempt(final Job job, final int attemptNo, final int token) {
    if (token != workToken) return;
    if (attemptNo >= job.totalAttempts) { fail(token, "too_long"); return; }
    final int profile = job.attempts[attemptNo];
    final int longSideCap = PROFILE_LONG_SIDE[profile];
    int srcLong = Math.max(job.dw, job.dh);
    double scale = Math.min(1.0, longSideCap / (double) srcLong);
    final int targetW = even((int) Math.round(job.dw * scale));
    final int targetH = even((int) Math.round(job.dh * scale));
    final int bps = Math.max(96000, Math.min(PROFILE_MAX_BPS[profile], (int) Math.round(job.videoBudgetBps)));
    final File outFile = new File(job.cacheDir, "wh_video_try_" + token + "_" + attemptNo + ".mp4");
    try { if (outFile.exists()) outFile.delete(); } catch (Throwable ignored) {}
    synchronized (VideoCompressor.class) {
      if (token != workToken) return;
      attempt = attemptNo + 1;
      totalAttempts = job.totalAttempts;
      quality = PROFILE_LABEL[profile];
      percent = 0;
      currentOutFile = outFile;
    }
    try {
      MediaItem item = MediaItem.fromUri(job.uri);
      Presentation pres = Presentation.createForWidthAndHeight(targetW, targetH, Presentation.LAYOUT_SCALE_TO_FIT);
      EditedMediaItem edited = new EditedMediaItem.Builder(item).build();
      /* v92: HDR(갤럭시 고화질/HDR10+) 영상은 OpenGL 톤매핑으로 SDR 로 바꿔 안정적으로 인코딩한다. SDR 원본에는 영향 없음 */
      Composition composition = new Composition.Builder(new EditedMediaItemSequence.Builder(edited).build())
          .setEffects(new Effects(Collections.<AudioProcessor>emptyList(), Collections.<Effect>singletonList(pres)))
          .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
          .build();
      VideoEncoderSettings vs = new VideoEncoderSettings.Builder().setBitrate(bps).build();
      AudioEncoderSettings as = new AudioEncoderSettings.Builder().setBitrate(job.audioBps > 0 ? job.audioBps : 64000).build();
      /* v92: 요청한 해상도/비트레이트를 못 맞추는 기기에서 낮은 대체 인코더로 넘어가도록 폴백 허용 */
      DefaultEncoderFactory ef = new DefaultEncoderFactory.Builder(job.ctx)
          .setRequestedVideoEncoderSettings(vs)
          .setRequestedAudioEncoderSettings(as)
          .setEnableFallback(true)
          .build();
      final Transformer[] self = new Transformer[1];
      final Transformer transformer = new Transformer.Builder(job.ctx)
          .setEncoderFactory(ef)
          .setVideoMimeType(MimeTypes.VIDEO_H264)
          .setAudioMimeType(MimeTypes.AUDIO_AAC)
          .addListener(new Transformer.Listener() {
            @Override public void onCompleted(Composition composition, ExportResult exportResult) {
              if (token != workToken || currentTransformer != self[0]) return;
              currentTransformer = null;
              currentOutFile = null;
              long size = exportResult.fileSizeBytes > 0 ? exportResult.fileSizeBytes : outFile.length();
              android.util.Log.d("WoorijipVideo", "attempt " + attemptNo + " done size=" + size + " target=" + job.maxBytes + " " + targetW + "x" + targetH + " bps=" + bps);
              if (size > 0 && size <= job.maxBytes) {
                finishDone(token, outFile);
              } else {
                try { outFile.delete(); } catch (Throwable ignored) {}
                runAttempt(job, attemptNo + 1, token);
              }
            }
            @Override public void onError(Composition composition, ExportResult exportResult, ExportException exportException) {
              if (token != workToken || currentTransformer != self[0]) return;
              currentTransformer = null;
              currentOutFile = null;
              android.util.Log.w("WoorijipVideo", "attempt " + attemptNo + " error", exportException);
              try { outFile.delete(); } catch (Throwable ignored) {}
              if (attemptNo + 1 < job.totalAttempts) runAttempt(job, attemptNo + 1, token);
              else fail(token, "encode_failed");
            }
          })
          .build();
      self[0] = transformer;
      currentTransformer = transformer;
      final Handler h = MAIN;
      final long startedAt = System.currentTimeMillis();
      final int[] lastRaw = {-1};
      final int[] lastState = {-1};
      final long[] lastChangeAt = {startedAt};
      final Runnable poll = new Runnable() {
        @Override public void run() {
          if (token != workToken || currentTransformer != transformer) return;
          long now = System.currentTimeMillis();
          try {
            ProgressHolder ph = new ProgressHolder();
            int st = transformer.getProgress(ph);
            int raw = (st == Transformer.PROGRESS_STATE_AVAILABLE) ? ph.progress : -1;
            if (st != lastState[0] || raw != lastRaw[0]) {
              lastState[0] = st;
              lastRaw[0] = raw;
              lastChangeAt[0] = now;
            }
            if (st == Transformer.PROGRESS_STATE_AVAILABLE) {
              /* v92: 현재 시도 기준 0 → 95% 로 자연스럽게 차오르게 */
              int p = Math.min(PERCENT_CAP, Math.max(0, Math.round(ph.progress * PERCENT_CAP / 100f)));
              synchronized (VideoCompressor.class) {
                if (token == workToken && PHASE_RUNNING.equals(phase) && currentTransformer == transformer) {
                  if (p > percent) percent = p;
                }
              }
            }
          } catch (Throwable ignored) {}
          synchronized (VideoCompressor.class) {
            if (token != workToken || !PHASE_RUNNING.equals(phase) || currentTransformer != transformer) return;
          }
          /* v92: 워치독 — 진행이 멈춘 채 90초(마무리 먹싱 구간은 180초)를 넘기면 성급히 기다리지 않고 정리 후 다음 화질/실패 */
          long stallLimit = lastRaw[0] >= 95 ? STALL_MUX_MS : STALL_BASE_MS;
          if (now - lastChangeAt[0] >= stallLimit) {
            android.util.Log.w("WoorijipVideo", "attempt " + attemptNo + " stalled " + (now - lastChangeAt[0]) + "ms raw=" + lastRaw[0] + " state=" + lastState[0]);
            synchronized (VideoCompressor.class) {
              if (token != workToken || currentTransformer != transformer) return;
              currentTransformer = null;
              currentOutFile = null;
            }
            try { transformer.cancel(); } catch (Throwable ignored) {}
            try { outFile.delete(); } catch (Throwable ignored) {}
            if (attemptNo + 1 < job.totalAttempts) {
              synchronized (VideoCompressor.class) { if (token == workToken) percent = 0; }
              runAttempt(job, attemptNo + 1, token);
            } else {
              fail(token, "stalled");
            }
            return;
          }
          h.postDelayed(this, 300);
        }
      };
      android.util.Log.d("WoorijipVideo", "attempt " + attemptNo + " start " + targetW + "x" + targetH + " bps=" + bps + " audio=" + job.audioBps + " dur=" + job.durationSec);
      transformer.start(composition, outFile.getAbsolutePath());
      h.postDelayed(poll, 300);
    } catch (Throwable t) {
      android.util.Log.w("WoorijipVideo", "attempt " + attemptNo + " setup failed", t);
      synchronized (VideoCompressor.class) {
        if (currentOutFile == outFile) { currentTransformer = null; currentOutFile = null; }
      }
      try { outFile.delete(); } catch (Throwable ignored) {}
      if (attemptNo + 1 < job.totalAttempts) runAttempt(job, attemptNo + 1, token);
      else fail(token, "encode_failed");
    }
  }

  private static void finishDone(int token, File outFile) {
    synchronized (VideoCompressor.class) {
      if (token != workToken) { try { outFile.delete(); } catch (Throwable ignored) {} return; }
      resultFile = outFile;
      currentOutFile = null;
      phase = PHASE_DONE;
      percent = 100;
      error = "";
      message = "";
    }
    cleanupStaleFiles(outFile.getParentFile(), outFile);
  }

  private static void fail(int token, String code) {
    synchronized (VideoCompressor.class) {
      if (token != workToken) return;
      currentTransformer = null;
      File tmp = currentOutFile;
      currentOutFile = null;
      if (tmp != null) { try { tmp.delete(); } catch (Throwable ignored) {} }
      phase = PHASE_ERROR;
      percent = 0;
      error = code;
      if ("too_long".equals(code)) message = "동영상이 너무 길어 50MB 이하로 줄이지 못했어요. 영상을 짧게 나눠서 올려 주세요.";
      else if ("no_video".equals(code)) message = "동영상을 읽을 수 없어요. 다른 영상을 선택해 주세요.";
      else if ("probe_failed".equals(code)) message = "동영상을 읽을 수 없어요. 다른 영상을 선택해 주세요.";
      else if ("stalled".equals(code)) message = "동영상을 줄이는 데 시간이 너무 오래 걸려 멈췄어요. 영상을 짧게 나눠서 올려 주세요.";
      else if ("encode_failed".equals(code)) message = "동영상을 변환하지 못했어요. 다른 영상을 선택하거나 짧게 나눠서 올려 주세요.";
      else message = "";
    }
  }

  /* ------------------------------------------- v92: 네이티브 직접 스트리밍 업로드 */

  /** resultFile 을 Supabase Storage 업로드 URL 로 직접 POST 스트리밍한다. */
  public static synchronized String startUpload(final String url, final String anonKey, final String contentType) {
    File f = resultFile;
    if (f == null || !f.exists() || f.length() <= 0) return "{\"ok\":false,\"error\":\"no_result\"}";
    if ("uploading".equals(uploadPhase)) return "{\"ok\":false,\"error\":\"busy\"}";
    if (url == null || url.isEmpty() || !(url.startsWith("https://") || url.startsWith("http://"))) return "{\"ok\":false,\"error\":\"bad_url\"}";
    uploadToken++;
    final int tok = uploadToken;
    uploadPhase = "uploading";
    uploadPercent = 0;
    uploadError = "";
    uploadMessage = "";
    uploadUrl = "";
    uploadBytesSent = 0;
    uploadTotal = f.length();
    final File src = f;
    final String ct = (contentType == null || contentType.isEmpty()) ? "video/mp4" : contentType;
    Thread t = new Thread(new Runnable() { @Override public void run() { uploadOnThread(tok, src, url, anonKey, ct); } }, "wh-video-upload");
    t.setDaemon(true);
    t.start();
    return "{\"ok\":true,\"total\":" + uploadTotal + "}";
  }

  public static synchronized String uploadStatusJson() {
    return "{\"phase\":\"" + uploadPhase + "\",\"percent\":" + uploadPercent + ",\"ok\":" + "done".equals(uploadPhase)
        + ",\"error\":\"" + esc(uploadError) + "\",\"message\":\"" + esc(uploadMessage) + "\",\"url\":\"" + esc(uploadUrl)
        + "\",\"sent\":" + uploadBytesSent + ",\"total\":" + uploadTotal + "}";
  }

  public static synchronized void cancelUpload() {
    if (!"uploading".equals(uploadPhase)) return;
    cancelUploadLocked();
  }

  private static void cancelUploadLocked() {
    uploadToken++;
    uploadPhase = "error";
    uploadError = "cancelled";
    uploadMessage = "동영상 전송을 취소했어요.";
    uploadPercent = 0;
    HttpURLConnection c = currentUploadConn;
    currentUploadConn = null;
    try { if (c != null) c.disconnect(); } catch (Throwable ignored) {}
    try { if (resultFile != null) { resultFile.delete(); resultFile = null; } } catch (Throwable ignored) {}
  }

  private static String publicUrlFrom(String uploadUrl) {
    if (uploadUrl == null) return "";
    int i = uploadUrl.indexOf("/storage/v1/object/");
    if (i < 0) return uploadUrl;
    String tail = uploadUrl.substring(i + "/storage/v1/object/".length());
    if (tail.startsWith("public/")) return uploadUrl;
    return uploadUrl.substring(0, i) + "/storage/v1/object/public/" + tail;
  }

  private static String readStreamText(InputStream is) {
    if (is == null) return "";
    try {
      ByteArrayOutputStream bo = new ByteArrayOutputStream();
      byte[] buf = new byte[4096];
      int n, total = 0;
      while ((n = is.read(buf)) > 0) { bo.write(buf, 0, n); total += n; if (total > 16384) break; }
      return new String(bo.toByteArray(), "UTF-8");
    } catch (Throwable t) { return ""; }
  }

  private static void uploadOnThread(int tok, File src, String urlStr, String anonKey, String contentType) {
    HttpURLConnection conn = null;
    boolean ok = false;
    String errCode = "";
    String errMsg = "";
    try {
      URL u = new URL(urlStr);
      conn = (HttpURLConnection) u.openConnection();
      conn.setRequestMethod("POST");
      conn.setDoOutput(true);
      conn.setConnectTimeout(20000);
      conn.setReadTimeout(120000);
      conn.setUseCaches(false);
      conn.setFixedLengthStreamingMode(src.length());
      conn.setRequestProperty("apikey", anonKey == null ? "" : anonKey);
      conn.setRequestProperty("Authorization", "Bearer " + (anonKey == null ? "" : anonKey));
      conn.setRequestProperty("Content-Type", contentType);
      conn.setRequestProperty("cache-control", "3600");
      synchronized (VideoCompressor.class) {
        if (tok != uploadToken) errCode = "cancelled";
        else currentUploadConn = conn;
      }
      if (!"cancelled".equals(errCode)) {
        OutputStream os = conn.getOutputStream();
        InputStream is = new FileInputStream(src);
        try {
          long total = src.length();
          long sent = 0;
          int lastPct = -1;
          byte[] buf = new byte[64 * 1024];
          int n;
          while ((n = is.read(buf)) > 0) {
            if (tok != uploadToken) throw new UploadCancelled();
            os.write(buf, 0, n);
            sent += n;
            int pct = total > 0 ? (int) Math.round(sent * 100.0 / total) : 100;
            if (pct != lastPct) {
              lastPct = pct;
              synchronized (VideoCompressor.class) {
                if (tok == uploadToken) { uploadPercent = Math.min(99, pct); uploadBytesSent = sent; }
              }
            }
          }
          os.flush();
        } finally {
          try { is.close(); } catch (Throwable ignored) {}
          try { os.close(); } catch (Throwable ignored) {}
        }
        if (tok != uploadToken) throw new UploadCancelled();
        int code = conn.getResponseCode();
        if (code >= 200 && code < 300) {
          ok = true;
          readStreamText(conn.getInputStream());
        } else {
          errCode = "http_" + code;
          errMsg = readStreamText(conn.getErrorStream());
        }
      }
    } catch (UploadCancelled uc) {
      errCode = "cancelled";
    } catch (Throwable t) {
      if (tok != uploadToken) errCode = "cancelled";
      else { errCode = "upload_failed"; errMsg = String.valueOf(t.getMessage()); android.util.Log.w("WoorijipVideo", "upload error", t); }
    } finally {
      try { if (conn != null) conn.disconnect(); } catch (Throwable ignored) {}
      synchronized (VideoCompressor.class) {
        if (tok == uploadToken) {
          currentUploadConn = null;
          if (ok) {
            uploadPhase = "done";
            uploadPercent = 100;
            uploadBytesSent = uploadTotal;
            uploadError = "";
            uploadMessage = "";
            uploadUrl = publicUrlFrom(urlStr);
          } else {
            uploadPhase = "error";
            uploadPercent = 0;
            if ("cancelled".equals(errCode)) {
              uploadError = "cancelled";
              uploadMessage = "동영상 전송을 취소했어요.";
            } else {
              uploadError = errCode.isEmpty() ? "upload_failed" : errCode;
              if (errCode.startsWith("http_413")) uploadMessage = "동영상이 너무 커서 올리지 못했어요.";
              else if (errCode.startsWith("http_")) uploadMessage = "서버 오류(" + errCode.substring(5) + ")로 동영상을 올리지 못했어요. 잠시 후 다시 시도해 주세요.";
              else uploadMessage = "네트워크 문제로 동영상을 올리지 못했어요. 잠시 후 다시 시도해 주세요.";
              if (!errMsg.isEmpty()) android.util.Log.w("WoorijipVideo", "upload server response: " + errMsg);
            }
          }
          try { src.delete(); } catch (Throwable ignored) {}
          if (resultFile == src) resultFile = null;
          if (PHASE_DONE.equals(phase)) phase = PHASE_IDLE;
        } else {
          /* 취소되었거나 새 작업으로 대체된 업로드: 임시 파일 정리 */
          try { src.delete(); } catch (Throwable ignored) {}
          if (resultFile == src) resultFile = null;
        }
      }
    }
  }
}
EOF2

cat > android/app/src/main/java/com/woorijip/family/MyFirebaseService.java <<'EOF2'
package com.woorijip.family;
import android.app.*;import android.content.*;import android.media.*;import android.os.Build;import androidx.core.app.NotificationCompat;import com.google.firebase.messaging.FirebaseMessagingService;import com.google.firebase.messaging.RemoteMessage;import org.json.JSONObject;
public class MyFirebaseService extends FirebaseMessagingService{
  static final String CH="woorijip_push";
  // v64: "woorijip_push" 채널은 예전 버전에서 만들어진 채로 남아있어 중요도가 낮게 고정됐을 수 있다.
  // 안드로이드는 이미 만든 채널의 중요도를 코드로 다시 못 바꾸므로, 영상통화는 새 채널 ID로 분리한다.
  static final String CH_VIDEO="woorijip_video_v3";
  @Override public void onNewToken(String t){super.onNewToken(t);getSharedPreferences("woorijip_native",0).edit().putString("fcm_token",t).apply();}
  @Override public void onMessageReceived(RemoteMessage m){
    super.onMessageReceived(m);
    String title="완후율",body="새 메시지가 있어요",type="chat",from="";
    if(m.getNotification()!=null){if(m.getNotification().getTitle()!=null)title=m.getNotification().getTitle();if(m.getNotification().getBody()!=null)body=m.getNotification().getBody();}
    if(!m.getData().isEmpty()){if(m.getData().containsKey("title"))title=m.getData().get("title");if(m.getData().containsKey("body"))body=m.getData().get("body");if(m.getData().containsKey("type"))type=m.getData().get("type");if(m.getData().containsKey("sender_name"))from=m.getData().get("sender_name");}
    logPush(m,type,from);
    // v62: 발신자가 통화를 취소했다는 푸시 — 벨/진동/알림/오버레이를 모두 끄고 부재중 알림만 남긴다.
    if(type.equals("video_cancel")||(body!=null&&body.contains("영상통화 취소"))){
      try{new android.os.Handler(android.os.Looper.getMainLooper()).post(MainActivity::stopRingingStatic);}catch(Exception ignored){}
      try{CallOverlay.hide();}catch(Exception ignored){}
      try{androidx.core.app.NotificationManagerCompat.from(this).cancel(VIDEO_CALL_NOTIF_ID);}catch(Exception ignored){}
      getSharedPreferences("woorijip_native",0).edit().remove("pending_push").apply();
      try{
        NotificationManager cnm=(NotificationManager)getSystemService(NOTIFICATION_SERVICE);
        if(Build.VERSION.SDK_INT>=26){NotificationChannel cc=new NotificationChannel(CH,"완후율 알림",NotificationManager.IMPORTANCE_HIGH);cnm.createNotificationChannel(cc);}
        Intent oi=new Intent(this,MainActivity.class);oi.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP|Intent.FLAG_ACTIVITY_SINGLE_TOP|Intent.FLAG_ACTIVITY_NEW_TASK);
        PendingIntent opi=PendingIntent.getActivity(this,880012,oi,PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
        cnm.notify(880012,new NotificationCompat.Builder(this,CH).setSmallIcon(android.R.drawable.ic_dialog_info).setContentTitle("부재중 영상통화").setContentText((from.isEmpty()?"가족":from)+"님의 영상통화를 받지 못했어요").setAutoCancel(true).setContentIntent(opi).build());
      }catch(Exception e){android.util.Log.w("WoorijipCall","missed notif",e);}
      return;
    }
    // v63: 앱이 꺼져 있어도(=웹뷰 JS가 안 돌고 있어도) 여기서 바로 벨/진동을 울린다.
    // 이후 앱이 열려 받기/거절하면 JS의 stopIncomingRinging()이 같은 static 상태를 꺼준다.
    if(type.equals("video")){
      try{ MainActivity.startRingingWith(this); }catch(Exception e){ android.util.Log.w("WoorijipCall","native ring on push",e); }
      // v65: 벨/진동이 끝까지 울리도록 프로세스를 살려 둔다. (고우선순위 푸시는 백그라운드 포그라운드 서비스 시작이 허용됨)
      try{ androidx.core.content.ContextCompat.startForegroundService(this,new Intent(this,CallRingService.class)); }catch(Throwable e){ android.util.Log.w("WoorijipCall","ring keepalive start failed",e); }
    }
    long sentTime=System.currentTimeMillis();
    try{JSONObject o=new JSONObject();o.put("title",title);o.put("body",body);o.put("type",type);o.put("from",from);o.put("sentTime",String.valueOf(sentTime));getSharedPreferences("woorijip_native",0).edit().putString("pending_push",o.toString()).apply();}catch(Exception ignored){}
    NotificationManager nm=(NotificationManager)getSystemService(NOTIFICATION_SERVICE);
    if(Build.VERSION.SDK_INT>=26){
      NotificationChannel c=new NotificationChannel(CH,"완후율 알림",NotificationManager.IMPORTANCE_HIGH);c.setDescription("가족 메시지");c.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);nm.createNotificationChannel(c);
      NotificationChannel vc=new NotificationChannel(CH_VIDEO,"완후율 영상통화",NotificationManager.IMPORTANCE_HIGH);
      vc.setDescription("영상통화 수신 알림");vc.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);vc.enableVibration(true);vc.setVibrationPattern(new long[]{0,800,600,800,600,800,600});
      try{ vc.setSound(RingtoneManager.getActualDefaultRingtoneUri(this,RingtoneManager.TYPE_RINGTONE), new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()); }catch(Exception ignored){}
      vc.setBypassDnd(true);
      nm.createNotificationChannel(vc);
    }
    Intent i=new Intent(this,MainActivity.class);i.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP|Intent.FLAG_ACTIVITY_SINGLE_TOP|Intent.FLAG_ACTIVITY_NEW_TASK);i.putExtra("type",type);i.putExtra("from",from);i.putExtra("title",title);i.putExtra("body",body);i.putExtra("sentTime",String.valueOf(sentTime));
    // v62: 영상통화 알림은 고정 ID를 써서 쌓이지 않게 하고, 나중에 자바/JS에서 확실히 취소할 수 있게 한다.
    int req=type.equals("video")?VIDEO_CALL_NOTIF_ID:(int)(System.currentTimeMillis()&0x7fffffff);
    PendingIntent pi=PendingIntent.getActivity(this,req,i,PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
    NotificationCompat.Builder b=new NotificationCompat.Builder(this,type.equals("video")?CH_VIDEO:CH).setSmallIcon(android.R.drawable.ic_dialog_info).setContentTitle(type.equals("video")?"영상통화 요청":title).setContentText(type.equals("video")?from+"님의 영상통화입니다":body).setStyle(new NotificationCompat.BigTextStyle().bigText(type.equals("video")?from+"님의 영상통화입니다":body)).setPriority(NotificationCompat.PRIORITY_MAX).setCategory(type.equals("video")?NotificationCompat.CATEGORY_CALL:NotificationCompat.CATEGORY_MESSAGE).setAutoCancel(!type.equals("video")).setOngoing(type.equals("video")).setContentIntent(pi);
    if(type.equals("video")){
      b.setFullScreenIntent(pi,true);
      b.setVisibility(NotificationCompat.VISIBILITY_PUBLIC);
      b.setTimeoutAfter(45000);
      // v60: 알림에 직접 [거절] [받기] 버튼을 단다. (앱이 꺼져 있어도 표시)
      Intent ai=new Intent(this,MainActivity.class);ai.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP|Intent.FLAG_ACTIVITY_SINGLE_TOP|Intent.FLAG_ACTIVITY_NEW_TASK);
      ai.putExtra("type",type);ai.putExtra("from",from);ai.putExtra("title",title);ai.putExtra("body",body);ai.putExtra("sentTime",String.valueOf(sentTime));ai.putExtra("action","accept");
      PendingIntent acceptPi=PendingIntent.getActivity(this,req+1,ai,PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
      Intent ri=new Intent(this,CallActionReceiver.class);ri.setAction("com.woorijip.family.CALL_REJECT");ri.putExtra("from",from);
      PendingIntent rejectPi=PendingIntent.getBroadcast(this,req+2,ri,PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
      b.addAction(android.R.drawable.ic_menu_close_clear_cancel,"거절",rejectPi);
      b.addAction(android.R.drawable.ic_menu_call,"받기",acceptPi);
    }
    // v62: 지난 통화 알림이 남아 있으면 같은 ID 갱신은 조용히 넘어가 팝업이 안 뜰 수 있어, 먼저 지우고 새로 올린다.
    if(type.equals("video")){try{nm.cancel(req);}catch(Exception ignored){}}
    try{
      Notification built=b.build();
      if(type.equals("video"))built.flags|=Notification.FLAG_INSISTENT; // 알림 소리/진동을 받거나 지울 때까지 반복
      nm.notify(req,built);
    }catch(Exception e){android.util.Log.e("WoorijipCall","notify failed",e);}
    // v61: 앱이 꺼져 있어도 화면에 받기/거절 창을 직접 띄운다('다른 앱 위에 표시' 권한 필요). 앱이 화면에 떠 있으면 웹 화면이 처리한다.
    if(type.equals("video")&&!MainActivity.inForeground){
      try{CallOverlay.show(this,from,sentTime);}catch(Exception e){android.util.Log.w("WoorijipCall","overlay",e);}
    }
  }
  static final int VIDEO_CALL_NOTIF_ID=880011;
  // v62: 푸시가 언제/어떤 우선순위로 도착했는지 기록한다. (홈 화면 '완후율' 제목 길게 누르기로 확인)
  void logPush(RemoteMessage m,String type,String from){
    try{
      long now=System.currentTimeMillis();long st=m.getSentTime();
      String pr=m.getPriority()==1?"high":(m.getPriority()==2?"normal":"?");
      String op=m.getOriginalPriority()==1?"high":(m.getOriginalPriority()==2?"normal":"?");
      boolean notif=androidx.core.app.NotificationManagerCompat.from(this).areNotificationsEnabled();
      boolean ov=Build.VERSION.SDK_INT<23||android.provider.Settings.canDrawOverlays(this);
      String line=new java.text.SimpleDateFormat("MM-dd HH:mm:ss",java.util.Locale.KOREA).format(new java.util.Date(now))+" "+type+" "+from+" 지연="+(st>0?String.valueOf((now-st)/1000.0)+"초":"?")+" 우선순위="+op+"→"+pr+" 알림="+(notif?"ON":"OFF")+" 오버레이권한="+(ov?"ON":"OFF")+" 앱화면="+(MainActivity.inForeground?"ON":"OFF");
      android.content.SharedPreferences sp=getSharedPreferences("woorijip_native",0);
      String old=sp.getString("push_log","");
      String[] arr=old.isEmpty()?new String[0]:old.split("\n");
      StringBuilder sb=new StringBuilder();
      for(int k=Math.max(0,arr.length-19);k<arr.length;k++)sb.append(arr[k]).append("\n");
      sb.append(line);
      sp.edit().putString("push_log",sb.toString()).apply();
    }catch(Exception ignored){}
  }
}
EOF2
cat > android/app/src/main/java/com/woorijip/family/CallActionReceiver.java <<'EOF2'
package com.woorijip.family;
import android.content.*;import androidx.core.app.NotificationManagerCompat;import java.io.OutputStream;import java.net.HttpURLConnection;import java.net.URL;import org.json.*;
// v60: 알림의 [거절] 버튼. 앱이 꺼져 있어도 벨/진동/알림을 끄고, 발신자에게 거절 신호를 보낸다(실패해도 무시).
public class CallActionReceiver extends BroadcastReceiver{
  @Override public void onReceive(final Context ctx,Intent intent){
    final String from=intent.getStringExtra("from");
    try{MainActivity.stopRingingStatic();}catch(Exception ignored){}
    try{CallOverlay.hide();}catch(Exception ignored){}
    try{NotificationManagerCompat.from(ctx).cancel(MyFirebaseService.VIDEO_CALL_NOTIF_ID);}catch(Exception ignored){}
    final SharedPreferences p=ctx.getSharedPreferences("woorijip_native",0);
    p.edit().remove("pending_push").apply();
    final String me=p.getString("user_name","");
    if(from==null||from.isEmpty()||me.isEmpty()){try{p.edit().putString("call_last","거절 신호 못 보냄: 발신자/내 이름 없음 (from="+from+", me="+me+")").apply();}catch(Exception ignored){}return;}
    final PendingResult pr=goAsync();
    new Thread(()->{
      String result="미전송";
      for(int attempt=1;attempt<=3;attempt++){
        HttpURLConnection c=null;
        try{
          URL url=new URL("https://ogrqjrtulhrpuuqnymkh.supabase.co/realtime/v1/api/broadcast");
          c=(HttpURLConnection)url.openConnection();c.setConnectTimeout(6000);c.setReadTimeout(6000);c.setRequestMethod("POST");c.setDoOutput(true);
          c.setRequestProperty("Content-Type","application/json");
          c.setRequestProperty("apikey","sb_publishable_gDdHqSfhl28EboFlW-dORA_XJrYZVqN");
          c.setRequestProperty("Authorization","Bearer sb_publishable_gDdHqSfhl28EboFlW-dORA_XJrYZVqN");
          JSONObject payload=new JSONObject();payload.put("type","reject");payload.put("from",me);payload.put("to",from);
          JSONObject msg=new JSONObject();msg.put("topic","woorijip-video-call");msg.put("event","video");msg.put("payload",payload);msg.put("private",false);
          JSONObject body=new JSONObject();body.put("messages",new JSONArray().put(msg));
          try(OutputStream os=c.getOutputStream()){os.write(body.toString().getBytes("UTF-8"));}
          int code=c.getResponseCode();
          result="HTTP="+code+" (시도 "+attempt+")";
          android.util.Log.d("WoorijipCall","reject broadcast code="+code);
          if(code>=200&&code<300)break;
        }catch(Exception e){result="실패: "+e.getClass().getSimpleName()+" (시도 "+attempt+")";android.util.Log.w("WoorijipCall","reject broadcast",e);}
        finally{if(c!=null)c.disconnect();}
        try{Thread.sleep(800);}catch(Exception ignored){}
      }
      try{p.edit().putString("call_last",new java.text.SimpleDateFormat("MM-dd HH:mm:ss",java.util.Locale.KOREA).format(new java.util.Date())+" "+from+"에게 "+result).apply();}catch(Exception ignored){}
      pr.finish();
    }).start();
  }
}
EOF2
cat > android/app/src/main/java/com/woorijip/family/CallOverlay.java <<'EOF2'
package com.woorijip.family;
import android.content.*;import android.graphics.Color;import android.graphics.PixelFormat;import android.graphics.Typeface;import android.graphics.drawable.GradientDrawable;import android.os.*;import android.provider.Settings;import android.util.TypedValue;import android.view.*;import android.widget.*;import androidx.core.app.NotificationManagerCompat;
// v61: 앱이 꺼진 상태에서 영상통화가 오면 FCM 서비스가 이 창을 직접 띄운다. (웹 화면의 받기/거절 창과 같은 모양)
public class CallOverlay{
  static View root;static WindowManager wm;static Runnable timeout;
  static final Handler H=new Handler(Looper.getMainLooper());
  static int dp(Context c,int v){return (int)TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP,v,c.getResources().getDisplayMetrics());}
  static void hide(){H.post(CallOverlay::hideNow);}
  static void hideNow(){
    if(timeout!=null){H.removeCallbacks(timeout);timeout=null;}
    try{if(root!=null&&wm!=null)wm.removeView(root);}catch(Exception ignored){}
    root=null;
  }
  static TextView label(Context c,String t,int sp,String color,boolean bold){
    TextView v=new TextView(c);v.setText(t);v.setTextSize(TypedValue.COMPLEX_UNIT_SP,sp);v.setTextColor(Color.parseColor(color));v.setGravity(Gravity.CENTER);
    if(bold)v.setTypeface(null,Typeface.BOLD);return v;
  }
  static TextView button(Context c,String t,String bg,String fg){
    TextView v=label(c,t,15,fg,true);
    GradientDrawable g=new GradientDrawable();g.setColor(Color.parseColor(bg));g.setCornerRadius(dp(c,16));v.setBackground(g);
    v.setPadding(0,dp(c,14),0,dp(c,14));return v;
  }
  static void show(final Context ctx,final String fromRaw,final long sentTime){
    final Context app=ctx.getApplicationContext();
    final String from=(fromRaw==null||fromRaw.isEmpty())?"가족":fromRaw;
    H.post(()->{
      try{
        if(Build.VERSION.SDK_INT>=23&&!Settings.canDrawOverlays(app)){android.util.Log.w("WoorijipCall","overlay permission missing");return;}
        hideNow();
        wm=(WindowManager)app.getSystemService(Context.WINDOW_SERVICE);
        FrameLayout bg=new FrameLayout(app);bg.setBackgroundColor(Color.argb(210,7,10,15));bg.setClickable(true);
        LinearLayout card=new LinearLayout(app);card.setOrientation(LinearLayout.VERTICAL);card.setGravity(Gravity.CENTER_HORIZONTAL);
        GradientDrawable cg=new GradientDrawable();cg.setColor(Color.WHITE);cg.setCornerRadius(dp(app,28));card.setBackground(cg);
        card.setPadding(dp(app,20),dp(app,28),dp(app,20),dp(app,24));
        TextView av=label(app,"👤",38,"#172033",false);
        GradientDrawable ag=new GradientDrawable();ag.setShape(GradientDrawable.OVAL);ag.setColor(Color.parseColor("#EEF4F9"));av.setBackground(ag);
        card.addView(av,new LinearLayout.LayoutParams(dp(app,82),dp(app,82)));
        LinearLayout.LayoutParams nl=new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,ViewGroup.LayoutParams.WRAP_CONTENT);nl.topMargin=dp(app,14);
        card.addView(label(app,from,22,"#172033",true),nl);
        LinearLayout.LayoutParams sl=new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,ViewGroup.LayoutParams.WRAP_CONTENT);sl.topMargin=dp(app,6);
        card.addView(label(app,"영상통화를 걸었습니다.",15,"#7A8696",false),sl);
        LinearLayout row=new LinearLayout(app);row.setOrientation(LinearLayout.HORIZONTAL);
        TextView rej=button(app,"거절","#F2F4F7","#5F6B7A");TextView acc=button(app,"받기","#2F80ED","#FFFFFF");
        LinearLayout.LayoutParams bl=new LinearLayout.LayoutParams(0,ViewGroup.LayoutParams.WRAP_CONTENT,1f);bl.rightMargin=dp(app,5);
        LinearLayout.LayoutParams br=new LinearLayout.LayoutParams(0,ViewGroup.LayoutParams.WRAP_CONTENT,1f);br.leftMargin=dp(app,5);
        row.addView(rej,bl);row.addView(acc,br);
        LinearLayout.LayoutParams rl=new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.WRAP_CONTENT);rl.topMargin=dp(app,22);
        card.addView(row,rl);
        int w=Math.min(app.getResources().getDisplayMetrics().widthPixels-dp(app,48),dp(app,420));
        FrameLayout.LayoutParams fl=new FrameLayout.LayoutParams(w,ViewGroup.LayoutParams.WRAP_CONTENT,Gravity.CENTER);
        bg.addView(card,fl);
        rej.setOnClickListener(v->{
          hideNow();
          Intent i=new Intent(app,CallActionReceiver.class);i.setAction("com.woorijip.family.CALL_REJECT");i.putExtra("from",from);app.sendBroadcast(i);
        });
        acc.setOnClickListener(v->{
          hideNow();
          try{MainActivity.stopRingingStatic();}catch(Exception ignored){}
          try{NotificationManagerCompat.from(app).cancel(MyFirebaseService.VIDEO_CALL_NOTIF_ID);}catch(Exception ignored){}
          Intent i=new Intent(app,MainActivity.class);i.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP|Intent.FLAG_ACTIVITY_SINGLE_TOP|Intent.FLAG_ACTIVITY_NEW_TASK);
          i.putExtra("type","video");i.putExtra("from",from);i.putExtra("title","영상통화");i.putExtra("body",from+"님의 영상통화입니다");i.putExtra("sentTime",String.valueOf(sentTime));i.putExtra("action","accept");
          try{app.startActivity(i);}catch(Exception e){android.util.Log.w("WoorijipCall","accept start",e);}
        });
        int type=Build.VERSION.SDK_INT>=26?WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY:WindowManager.LayoutParams.TYPE_PHONE;
        WindowManager.LayoutParams lp=new WindowManager.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.MATCH_PARENT,type,
          WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE|WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN|WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS|WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,PixelFormat.TRANSLUCENT);
        wm.addView(bg,lp);root=bg;
        // 아무도 받지 않으면 45초 뒤 자동으로 닫고 벨/알림도 끈다. (웹 화면의 30초 부재중 처리와 별개)
        timeout=()->{try{MainActivity.stopRingingStatic();}catch(Exception ignored){}try{NotificationManagerCompat.from(app).cancel(MyFirebaseService.VIDEO_CALL_NOTIF_ID);}catch(Exception ignored){}hideNow();};
        H.postDelayed(timeout,45000);
      }catch(Exception e){android.util.Log.w("WoorijipCall","overlay show",e);}
    });
  }
}
EOF2
cat > android/app/src/main/java/com/woorijip/family/NativeLocationService.java <<'EOF2'
package com.woorijip.family;
import android.Manifest;import android.app.*;import android.content.*;import android.content.pm.PackageManager;import android.content.pm.ServiceInfo;import android.os.*;import androidx.annotation.NonNull;import androidx.core.app.NotificationCompat;import com.google.android.gms.location.*;import com.google.android.gms.tasks.CancellationTokenSource;import java.io.*;import java.net.*;import java.util.concurrent.ExecutorService;import java.util.concurrent.Executors;import org.json.*;
// v64: 앱이 꺼져 있어도 계속 위치를 올리는 포그라운드 서비스.
//  - 정지해 있어도 30초마다 위치(updated_at)를 갱신한다. (예전엔 5m 이상 움직여야만 전송해서, 가만히 있으면 5분 뒤 'GPS 연결 중'으로 보였다)
//  - 관리자가 서버에서 위치 공유를 꺼 두었으면 앱이 꺼져 있어도 전송하지 않고 서비스를 멈춘다.
//  - 최근 전송 결과를 기록해 앱에서 확인할 수 있다. (홈 화면 '완후율' 제목 길게 누르기)
public class NativeLocationService extends Service{
  static final String CH="woorijip_location_v2";
  static final String BASE="https://ogrqjrtulhrpuuqnymkh.supabase.co";
  static final String KEY="sb_publishable_gDdHqSfhl28EboFlW-dORA_XJrYZVqN";
  FusedLocationProviderClient client;LocationCallback callback;
  final ExecutorService io=Executors.newSingleThreadExecutor();
  long lastSentAt=0;double lastSentLat=Double.NaN,lastSentLng=Double.NaN;
  boolean allowedCache=true;long allowedCheckedAt=0;
  @Override public void onCreate(){super.onCreate();createChannel();android.util.Log.d("WoorijipGPS","SERVICE_CREATE");}
  @Override public int onStartCommand(Intent i,int f,int id){
    Notification n=new NotificationCompat.Builder(this,CH).setSmallIcon(android.R.drawable.ic_menu_mylocation).setContentTitle("완후율 위치 공유").setContentText("가족에게 현재 위치를 공유하고 있어요").setOngoing(true).setPriority(NotificationCompat.PRIORITY_LOW).build();
    try{
      if(Build.VERSION.SDK_INT>=29)startForeground(7,n,ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);else startForeground(7,n);
    }catch(Exception e){
      android.util.Log.e("WoorijipGPS","startForeground",e);
      note(getSharedPreferences("woorijip_native",0),"서비스 시작 실패: "+e.getClass().getSimpleName());
      stopSelf();return START_NOT_STICKY;
    }
    startUpdates();
    return START_STICKY;
  }
  void startUpdates(){
    if(Build.VERSION.SDK_INT>=23&&checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED&&checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)!=PackageManager.PERMISSION_GRANTED){
      android.util.Log.e("WoorijipGPS","NO_LOCATION_PERMISSION");
      note(getSharedPreferences("woorijip_native",0),"위치 권한 없음");
      stopSelf();return;
    }
    stopUpdates();
    client=LocationServices.getFusedLocationProviderClient(this);
    LocationRequest r=new LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY,10000).setMinUpdateIntervalMillis(5000).setMinUpdateDistanceMeters(0).setWaitForAccurateLocation(false).build();
    callback=new LocationCallback(){
      @Override public void onLocationAvailability(@NonNull LocationAvailability a){android.util.Log.d("WoorijipGPS","AVAILABLE="+a.isLocationAvailable());}
      @Override public void onLocationResult(@NonNull LocationResult lr){android.location.Location l=lr.getLastLocation();if(l!=null)onFix(l);}
    };
    try{
      client.requestLocationUpdates(r,callback,Looper.getMainLooper()).addOnSuccessListener(v->android.util.Log.d("WoorijipGPS","REQUEST_OK")).addOnFailureListener(e->android.util.Log.e("WoorijipGPS","requestLocationUpdates",e));
      CancellationTokenSource cts=new CancellationTokenSource();
      client.getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY,cts.getToken()).addOnSuccessListener(l->{if(l!=null)onFix(l);else android.util.Log.w("WoorijipGPS","CURRENT_FIX null");}).addOnFailureListener(e->android.util.Log.e("WoorijipGPS","getCurrentLocation",e));
    }catch(Exception e){android.util.Log.e("WoorijipGPS","location",e);}
  }
  void stopUpdates(){try{if(client!=null&&callback!=null)client.removeLocationUpdates(callback);}catch(Exception ignored){}callback=null;}
  static double dist(double a,double b,double c,double d){float[] r=new float[1];android.location.Location.distanceBetween(a,b,c,d,r);return r[0];}
  // 5m 이상 움직였거나, 마지막 전송 후 30초가 지났으면 전송한다.
  void onFix(android.location.Location l){
    double lat=l.getLatitude(),lng=l.getLongitude();long now=System.currentTimeMillis();
    android.util.Log.d("WoorijipGPS","FIX lat="+lat+" lng="+lng+" acc="+l.getAccuracy()+" age="+(now-l.getTime()));
    boolean moved=Double.isNaN(lastSentLat)||dist(lastSentLat,lastSentLng,lat,lng)>=5;
    if(moved||now-lastSentAt>=30000){lastSentAt=now;lastSentLat=lat;lastSentLng=lng;send(lat,lng,l.getAccuracy());}
  }
  void note(SharedPreferences p,String msg){
    try{p.edit().putString("loc_last",new java.text.SimpleDateFormat("MM-dd HH:mm:ss",java.util.Locale.KOREA).format(new java.util.Date())+" "+msg).apply();}catch(Exception ignored){}
  }
  // 서버(family_location_settings)에서 관리자가 이 사용자의 위치 공유를 껐는지 60초마다 확인. 확인 실패 시 직전 값을 유지한다.
  boolean sharingAllowed(String u){
    long now=System.currentTimeMillis();
    if(now-allowedCheckedAt<60000)return allowedCache;
    allowedCheckedAt=now;
    HttpURLConnection c=null;
    try{
      URL url=new URL(BASE+"/rest/v1/family_location_settings?select=sharing_enabled&limit=1&user_name=eq."+URLEncoder.encode(u,"UTF-8"));
      c=(HttpURLConnection)url.openConnection();c.setConnectTimeout(8000);c.setReadTimeout(8000);c.setRequestMethod("GET");
      c.setRequestProperty("apikey",KEY);c.setRequestProperty("Authorization","Bearer "+KEY);
      if(c.getResponseCode()==200){
        BufferedReader br=new BufferedReader(new InputStreamReader(c.getInputStream(),"UTF-8"));StringBuilder sb=new StringBuilder();String line;while((line=br.readLine())!=null)sb.append(line);br.close();
        JSONArray a=new JSONArray(sb.toString());
        allowedCache=a.length()==0?true:a.getJSONObject(0).optBoolean("sharing_enabled",true);
      }
    }catch(Exception e){android.util.Log.w("WoorijipGPS","sharingAllowed check failed",e);}
    finally{if(c!=null)c.disconnect();}
    return allowedCache;
  }
  void send(final double lat,final double lng,final float acc){
    io.execute(()->{
      HttpURLConnection c=null;
      SharedPreferences p=getSharedPreferences("woorijip_native",0);
      try{
        String u=p.getString("user_name","");boolean en=p.getBoolean("location_enabled",false);
        if(u.isEmpty()||!en){android.util.Log.w("WoorijipGPS","SEND_SKIP user="+u+" enabled="+en);note(p,"전송 건너뜀(사용자/공유 설정 없음)");return;}
        if(!sharingAllowed(u)){
          android.util.Log.w("WoorijipGPS","관리자가 위치 공유를 꺼 두어 서비스를 멈춥니다");
          p.edit().putBoolean("location_enabled",false).apply();
          note(p,"관리자 설정으로 위치 공유가 꺼져 서비스 중지");
          new Handler(Looper.getMainLooper()).post(()->stopSelf());
          return;
        }
        URL url=new URL(BASE+"/rest/v1/family_locations?on_conflict=user_name");
        c=(HttpURLConnection)url.openConnection();c.setConnectTimeout(8000);c.setReadTimeout(8000);c.setRequestMethod("POST");c.setDoOutput(true);
        c.setRequestProperty("Content-Type","application/json");c.setRequestProperty("apikey",KEY);c.setRequestProperty("Authorization","Bearer "+KEY);
        c.setRequestProperty("Prefer","resolution=merge-duplicates,return=minimal");
        JSONObject o=new JSONObject();o.put("user_name",u);o.put("latitude",lat);o.put("longitude",lng);o.put("accuracy",acc);
        java.text.SimpleDateFormat utc=new java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",java.util.Locale.US);utc.setTimeZone(java.util.TimeZone.getTimeZone("UTC"));o.put("updated_at",utc.format(new java.util.Date()));
        try(OutputStream os=c.getOutputStream()){os.write(o.toString().getBytes("UTF-8"));}
        int code=c.getResponseCode();
        android.util.Log.d("WoorijipGPS","SUPABASE="+code+" user="+u+" lat="+lat+" lng="+lng+" acc="+acc);
        note(p,"HTTP="+code+" 정확도="+Math.round(acc)+"m");
        Intent b=new Intent("com.woorijip.family.LOCATION_UPDATE");b.setPackage(getPackageName());b.putExtra("latitude",lat);b.putExtra("longitude",lng);b.putExtra("accuracy",acc);sendBroadcast(b);
      }catch(Exception e){
        android.util.Log.e("WoorijipGPS","SEND_ERROR",e);
        note(p,"전송 실패: "+e.getClass().getSimpleName());
      }finally{if(c!=null)c.disconnect();}
    });
  }
  void createChannel(){if(Build.VERSION.SDK_INT>=26){NotificationManager nm=(NotificationManager)getSystemService(NOTIFICATION_SERVICE);try{nm.deleteNotificationChannel("woorijip_location");}catch(Throwable ignored){}NotificationChannel lc=new NotificationChannel(CH,"위치 공유",NotificationManager.IMPORTANCE_LOW);lc.setShowBadge(false);nm.createNotificationChannel(lc);}}
  // 최근 앱 목록에서 앱을 밀어 닫아도 서비스가 이어지도록, 닫힌 직후 3초 뒤 다시 시작되게 예약해 둔다.
  @Override public void onTaskRemoved(Intent rootIntent){
    android.util.Log.w("WoorijipGPS","TASK_REMOVED - schedule restart");
    try{
      if(getSharedPreferences("woorijip_native",0).getBoolean("location_enabled",false)){
        Intent i=new Intent(getApplicationContext(),NativeLocationService.class);
        PendingIntent pi=Build.VERSION.SDK_INT>=26?PendingIntent.getForegroundService(getApplicationContext(),7001,i,PendingIntent.FLAG_ONE_SHOT|PendingIntent.FLAG_IMMUTABLE):PendingIntent.getService(getApplicationContext(),7001,i,PendingIntent.FLAG_ONE_SHOT);
        AlarmManager am=(AlarmManager)getSystemService(ALARM_SERVICE);
        if(am!=null)am.set(AlarmManager.ELAPSED_REALTIME_WAKEUP,SystemClock.elapsedRealtime()+3000,pi);
      }
    }catch(Exception e){android.util.Log.w("WoorijipGPS","restart schedule failed",e);}
    super.onTaskRemoved(rootIntent);
  }
  @Override public void onDestroy(){android.util.Log.w("WoorijipGPS","SERVICE_DESTROY");stopUpdates();try{io.shutdown();}catch(Exception ignored){}super.onDestroy();}
  @Override public IBinder onBind(Intent i){return null;}
}
EOF2
cat > android/app/src/main/java/com/woorijip/family/CallRingService.java <<'EOF2'
package com.woorijip.family;
import android.app.*;import android.content.*;import android.content.pm.ServiceInfo;import android.os.*;import androidx.core.app.NotificationCompat;
// v65: 영상통화 벨이 울리는 동안(최대 60초) 앱 프로세스가 멈추거나 정리되지 않도록 붙잡아 두는 짧은 포그라운드 서비스.
public class CallRingService extends Service{
  static CallRingService instance;
  static final String CH="woorijip_ring_keep";
  final Handler h=new Handler(Looper.getMainLooper());
  static void stopIfRunning(){try{if(instance!=null){instance.stopSelf();instance=null;}}catch(Throwable ignored){}}
  @Override public void onCreate(){super.onCreate();instance=this;}
  @Override public int onStartCommand(Intent i,int f,int id){
    try{
      NotificationManager nm=(NotificationManager)getSystemService(NOTIFICATION_SERVICE);
      if(Build.VERSION.SDK_INT>=26&&nm!=null)nm.createNotificationChannel(new NotificationChannel(CH,"통화 유지",NotificationManager.IMPORTANCE_MIN));
      Notification n=new NotificationCompat.Builder(this,CH).setSmallIcon(android.R.drawable.ic_menu_call).setContentTitle("영상통화 수신 중").setPriority(NotificationCompat.PRIORITY_MIN).setOngoing(true).build();
      if(Build.VERSION.SDK_INT>=34)startForeground(880020,n,ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE);else startForeground(880020,n);
    }catch(Throwable e){android.util.Log.w("WoorijipCall","CallRingService startForeground",e);stopSelf();return START_NOT_STICKY;}
    h.removeCallbacksAndMessages(null);
    h.postDelayed(()->stopSelf(),62000);
    return START_NOT_STICKY;
  }
  public void onTimeout(int startId){stopSelf();}
  public void onTimeout(int startId,int fgsType){stopSelf();}
  @Override public void onDestroy(){h.removeCallbacksAndMessages(null);if(instance==this)instance=null;super.onDestroy();}
  @Override public IBinder onBind(Intent i){return null;}
}
EOF2
cat > android/app/src/main/java/com/woorijip/family/BootReceiver.java <<'EOF2'
package com.woorijip.family;
import android.content.*;
// v64: 폰을 다시 켠 뒤/앱을 업데이트한 뒤에도, 위치 공유가 켜져 있었다면 앱을 열지 않아도 위치 서비스를 다시 시작한다.
// v80: 부팅/앱 업데이트/시간·시간대 변경 때마다 시간대별 아이콘 워커를 다시 예약하고, 필요하면 아이콘을 전환한다.
public class BootReceiver extends BroadcastReceiver{
  @Override public void onReceive(Context ctx,Intent intent){
    try{
      String a=intent==null?null:intent.getAction();
      boolean boot=Intent.ACTION_BOOT_COMPLETED.equals(a)||Intent.ACTION_MY_PACKAGE_REPLACED.equals(a);
      boolean timeChange=Intent.ACTION_TIME_CHANGED.equals(a)||Intent.ACTION_TIMEZONE_CHANGED.equals(a);
      if(!boot&&!timeChange)return;
      if(boot){
        SharedPreferences p=ctx.getSharedPreferences("woorijip_native",0);
        if(p.getBoolean("location_enabled",false)&&!p.getString("user_name","").isEmpty()){
          androidx.core.content.ContextCompat.startForegroundService(ctx,new Intent(ctx,NativeLocationService.class));
          android.util.Log.d("WoorijipGPS","BootReceiver restarted location service");
        }
      }
      IconSwitcher.ensureScheduled(ctx);
      IconSwitcher.applyIfNeeded(ctx);
    }catch(Exception e){android.util.Log.w("WoorijipGPS","BootReceiver",e);}
  }
}
EOF2
cat > android/app/src/main/java/com/woorijip/family/IconSwitcher.java <<'EOF2'
package com.woorijip.family;
import android.content.ComponentName;
import android.content.Context;
import android.content.pm.PackageManager;
import android.util.Log;
import androidx.work.ExistingPeriodicWorkPolicy;
import androidx.work.ExistingWorkPolicy;
import androidx.work.OneTimeWorkRequest;
import androidx.work.PeriodicWorkRequest;
import androidx.work.WorkManager;
import java.util.Calendar;
import java.util.concurrent.TimeUnit;

// v80: 시간대별 동적 앱 아이콘(아침 06~10시, 점심/낮 11~18시, 밤 19~05시).
// 안전 규칙:
//  - 앱이 포그라운드일 때 활성 launcher activity-alias를 끄면 시스템이 프로세스를 즉시 종료할 수 있으므로
//    전환은 앱이 백그라운드일 때만(onStop, WorkManager, BootReceiver) 수행한다.
//  - 이미 현재 시간대의 alias가 활성화되어 있으면 아무것도 호출하지 않는다(런처 깜박임 방지).
//  - 전환은 항상 DONT_KILL_APP 플래그로, 새 alias를 먼저 켠 뒤 기존 alias를 끈다.
public final class IconSwitcher{
  static final String TAG="WoorijipIcon";
  public static final int MORNING=0,AFTERNOON=1,NIGHT=2;
  static final String[] ALIAS_CLASS={"com.woorijip.family.LauncherMorning","com.woorijip.family.LauncherAfternoon","com.woorijip.family.LauncherNight"};
  static final String[] SLOT_NAME={"morning","afternoon","night"};
  static final String WORK_NEXT="woorijip_icon_slot_next";
  static final String WORK_HOURLY="woorijip_icon_slot_hourly";
  // AndroidManifest.xml에서 android:enabled="true"로 선언된 기본 alias (나머지 둘은 false)
  static final int DEFAULT_SLOT=NIGHT;

  private IconSwitcher(){}

  /** 기기 로컬 시각 기준 시간대: 6~10시 아침, 11~18시 점심/낮, 그 외(19~5시) 밤. */
  public static int slotForHour(int hour){
    if(hour>=6&&hour<11)return MORNING;
    if(hour>=11&&hour<19)return AFTERNOON;
    return NIGHT;
  }

  public static int slotForTime(long millis){
    Calendar c=Calendar.getInstance();
    c.setTimeInMillis(millis);
    return slotForHour(c.get(Calendar.HOUR_OF_DAY));
  }

  /** 다음 전환 시각(06:00, 11:00, 19:00)까지 남은 ms. 항상 1000ms 이상. */
  public static long millisUntilNextTransition(long nowMillis){
    Calendar next=Calendar.getInstance();
    next.setTimeInMillis(nowMillis);
    next.set(Calendar.MINUTE,0);next.set(Calendar.SECOND,0);next.set(Calendar.MILLISECOND,0);
    next.add(Calendar.HOUR_OF_DAY,1);
    for(int i=0;i<25;i++){
      int h=next.get(Calendar.HOUR_OF_DAY);
      if(h==6||h==11||h==19)break;
      next.add(Calendar.HOUR_OF_DAY,1);
    }
    long delay=next.getTimeInMillis()-nowMillis;
    return Math.max(1000L,delay);
  }

  static boolean isAliasEnabled(PackageManager pm,ComponentName cn,int slot){
    int st=pm.getComponentEnabledSetting(cn);
    if(st==PackageManager.COMPONENT_ENABLED_STATE_ENABLED)return true;
    if(st==PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)return slot==DEFAULT_SLOT;
    return false; // DISABLED / DISABLED_USER / DISABLED_UNTIL_USED
  }

  /** 현재 시간대와 활성 alias가 다를 때만 전환한다. 포그라운드면 하지 않는다. */
  public static synchronized boolean applyIfNeeded(Context ctx){
    if(ctx==null)return false;
    if(MainActivity.isAppForeground()){Log.d(TAG,"foreground - icon switch deferred");return false;}
    try{
      int target=slotForTime(System.currentTimeMillis());
      PackageManager pm=ctx.getPackageManager();
      ComponentName[] cns=new ComponentName[3];
      boolean[] cur=new boolean[3];
      boolean needs=false;
      for(int i=0;i<3;i++){
        cns[i]=new ComponentName(ctx.getPackageName(),ALIAS_CLASS[i]);
        cur[i]=isAliasEnabled(pm,cns[i],i);
        if(cur[i]!=(i==target))needs=true;
      }
      if(!needs)return false;
      // 새 아이콘을 먼저 켜고 나머지를 끈다. DONT_KILL_APP 필수.
      if(!cur[target])pm.setComponentEnabledSetting(cns[target],PackageManager.COMPONENT_ENABLED_STATE_ENABLED,PackageManager.DONT_KILL_APP);
      for(int i=0;i<3;i++){
        if(i!=target&&cur[i]&&pm.getComponentEnabledSetting(cns[i])!=PackageManager.COMPONENT_ENABLED_STATE_DISABLED){
          pm.setComponentEnabledSetting(cns[i],PackageManager.COMPONENT_ENABLED_STATE_DISABLED,PackageManager.DONT_KILL_APP);
        }
      }
      try{ctx.getSharedPreferences("woorijip_native",0).edit().putInt("icon_slot",target).putString("icon_slot_name",SLOT_NAME[target]).apply();}catch(Throwable ignored){}
      Log.d(TAG,"icon slot -> "+SLOT_NAME[target]);
      return true;
    }catch(Throwable t){
      Log.w(TAG,"applyIfNeeded",t);
      return false;
    }
  }

  /** 다음 전환 시각(06/11/19시) 1회 워커 + 1시간 주기 보조 워커를 예약한다. */
  public static void ensureScheduled(Context ctx){
    try{
      Context app=ctx.getApplicationContext();
      scheduleNext(ctx);
      PeriodicWorkRequest p=new PeriodicWorkRequest.Builder(IconSwitchWorker.class,1,TimeUnit.HOURS).build();
      WorkManager.getInstance(app).enqueueUniquePeriodicWork(WORK_HOURLY,ExistingPeriodicWorkPolicy.KEEP,p);
    }catch(Throwable t){Log.w(TAG,"ensureScheduled",t);}
  }

  public static void scheduleNext(Context ctx){
    try{
      Context app=ctx.getApplicationContext();
      long delay=millisUntilNextTransition(System.currentTimeMillis());
      OneTimeWorkRequest r=new OneTimeWorkRequest.Builder(IconSwitchWorker.class).setInitialDelay(delay,TimeUnit.MILLISECONDS).build();
      WorkManager.getInstance(app).enqueueUniqueWork(WORK_NEXT,ExistingWorkPolicy.REPLACE,r);
    }catch(Throwable t){Log.w(TAG,"scheduleNext",t);}
  }

  /** MainActivity.onStop()에서 포그라운드 액티비티가 0이 되면 호출된다. */
  public static void onAppBackgrounded(Context ctx){
    applyIfNeeded(ctx);
    scheduleNext(ctx);
  }
}
EOF2
cat > android/app/src/main/java/com/woorijip/family/IconSwitchWorker.java <<'EOF2'
package com.woorijip.family;
import android.content.Context;
import android.util.Log;
import androidx.annotation.NonNull;
import androidx.work.Worker;
import androidx.work.WorkerParameters;

// v80: 시간대 전환 워커. 앱이 포그라운드면 전환하지 않고 onStop(백그라운드 전환 시점)으로 미루며, 다음 전환 워커를 계속 이어 예약한다.
public class IconSwitchWorker extends Worker{
  public IconSwitchWorker(@NonNull Context ctx,@NonNull WorkerParameters params){super(ctx,params);}
  @NonNull @Override public Result doWork(){
    Context ctx=getApplicationContext();
    try{
      if(MainActivity.isAppForeground()){
        Log.d("WoorijipIcon","worker: app foreground - defer to onStop");
      }else{
        IconSwitcher.applyIfNeeded(ctx);
      }
      IconSwitcher.scheduleNext(ctx);
    }catch(Throwable t){Log.w("WoorijipIcon","worker",t);}
    return Result.success();
  }
}
EOF2
node scripts/patch-android.mjs

echo "=== STEP: Set version and stable signing key ==="

set -e
python3 - <<'PY'
import re
from pathlib import Path
p = Path('android/app/build.gradle')
s = p.read_text()
s = re.sub(r'versionCode\s+\d+', 'versionCode 92', s, count=1)
s = re.sub(r'versionName\s+"[^"]*"', 'versionName "9.2"', s, count=1)
p.write_text(s)
print('[v92] version bumped:', [l.strip() for l in s.splitlines() if 'versionCode' in l or 'versionName' in l][:2])
PY
KS=android/app/wanhuyul-release.keystore
: > "$KS"
if [ -n "$WH_KEYSTORE_B64" ]; then
  printf '%s' "$WH_KEYSTORE_B64" | base64 --decode > "$KS" || true
fi
echo "keystore bytes: $(wc -c < "$KS")"
if [ -s "$KS" ] && keytool -list -keystore "$KS" -storepass wanhuyulpass123 -alias wanhuyul >/dev/null 2>&1; then
  echo "[v78] stable keystore OK - 서명 고정"
  python3 - <<'PY'
from pathlib import Path
p = Path('android/app/build.gradle')
s = p.read_text()
if 'signingConfigs' not in s:
    cfg = ("    signingConfigs {\n"
           "        stable {\n"
           "            storeFile file('wanhuyul-release.keystore')\n"
           "            storePassword 'wanhuyulpass123'\n"
           "            keyAlias 'wanhuyul'\n"
           "            keyPassword 'wanhuyulpass123'\n"
           "        }\n"
           "    }\n")
    s = s.replace('    buildTypes {', cfg + '    buildTypes {', 1)
    s = s.replace('    buildTypes {\n', '    buildTypes {\n        debug {\n            signingConfig signingConfigs.stable\n        }\n', 1)
    p.write_text(s)
print('[v78] gradle signing patched:', 'signingConfigs.stable' in p.read_text())
PY
else
  echo "[v78] stable keystore 없음/열기 실패 - 기본 debug 서명으로 빌드합니다"
  rm -f "$KS"
fi
grep -n "versionCode\|versionName\|signingConfig" android/app/build.gradle | head -10

echo "=== STEP: Build debug APK ==="

set -e
mkdir -p ~/.gradle/init.d
cat > ~/.gradle/init.d/mirror.gradle <<'EOF2'
// Maven Central 이 일시적으로 403 을 돌려주는 경우를 위해 구글 미러를 가장 먼저 조회한다.
def MIRROR='https://maven-central.storage-download.googleapis.com/maven2/'
settingsEvaluated { settings ->
  settings.pluginManagement.repositories { maven { url MIRROR } }
}
allprojects {
  buildscript.repositories { maven { url MIRROR } }
  repositories { maven { url MIRROR } }
}
EOF2
cd android
for attempt in 1 2 3; do
  if ./gradlew assembleDebug --stacktrace; then exit 0; fi
  echo "빌드 실패(시도 $attempt/3) - 잠시 후 다시 시도합니다"
  sleep 20
done
exit 1
