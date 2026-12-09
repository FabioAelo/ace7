/* ACE7 — participantes avulsos de homologação
   Isolados de atletas, inscrições, partidas oficiais e Elo.
*/
(() => {
  'use strict';
  const css = `
  #ace7TestParticipants{margin-top:18px}#ace7TestParticipants .test-card{background:#fff;border:1px solid #dce5f0;border-radius:14px;padding:22px;box-shadow:0 8px 24px #0b27420b}
  #ace7TestParticipants h2{font-size:21px;color:#09264b;margin:0 0 6px}
  #ace7TestParticipants .hint{font-size:13px;color:#647084;line-height:1.5;margin:0 0 14px}
  #ace7TestParticipants label{display:block;font-weight:700;font-size:13px;margin:12px 0 6px}
  #ace7TestParticipants input,#ace7TestParticipants select{width:100%;padding:11px;border:1px solid #ccd3df;border-radius:8px;font-size:14px;background:#fff}
  #ace7TestParticipants .grid{display:grid;grid-template-columns:1fr 1fr;gap:12px}
  #ace7TestParticipants button{border:0;border-radius:8px;padding:11px 15px;font-size:13px;font-weight:700;cursor:pointer;background:#0b1f3b;color:#fff;margin-top:14px}
  #ace7TestParticipants button:disabled{opacity:.55;cursor:wait}
  #ace7TestParticipants .alt{background:#e9edf3;color:#09264b}
  #ace7TestParticipants .msg{padding:10px 12px;border-radius:8px;margin:12px 0;font-size:13px;background:#edf3f8;color:#173453}
  #ace7TestParticipants .error{background:#fff0ee;color:#9b2520}
  #ace7TestParticipants .person{display:flex;justify-content:space-between;gap:12px;align-items:center;border:1px solid #e0e6ee;border-radius:9px;padding:11px;margin-top:8px}
  #ace7TestParticipants .person small{display:block;color:#647084;margin-top:3px}
  #ace7TestParticipants .delete{background:#fff0ee;color:#9b2520;margin:0}
  @media(max-width:650px){#ace7TestParticipants .test-card{padding:16px}#ace7TestParticipants .grid{grid-template-columns:1fr}#ace7TestParticipants .person{align-items:flex-start;flex-direction:column}}
  `;
  const style=document.createElement('style');style.textContent=css;document.head.appendChild(style);
  function boot(){
    const dashboard=document.getElementById('dashboard'),db=window.ace7SupabaseClient;
    if(!dashboard||!db){setTimeout(boot,300);return;}
    if(document.getElementById('ace7TestParticipants'))return;
    install(dashboard,db);
  }
  function install(dashboard,db){
    const root=document.createElement('section');root.id='ace7TestParticipants';
    root.innerHTML=`<div class="test-card">
      <h2>Homologação — participantes avulsos</h2>
      <p class="hint">Cadastre nomes fictícios sem criar contas ou atletas reais. Estes registros ficam identificados como TESTE e não geram inscrições, partidas oficiais nem Elo. Disponível em torneios em rascunho.</p>
      <div class="grid">
        <div><label for="ace7TestTournament">Torneio</label><select id="ace7TestTournament"><option value="">Carregando torneios…</option></select></div>
        <div><label for="ace7TestCategory">Categoria (opcional)</label><select id="ace7TestCategory" disabled><option value="">Todas as categorias</option></select></div>
      </div>
      <div id="ace7TestMessage" class="msg">Carregando…</div>
      <div class="grid">
        <div><label for="ace7TestName">Nome do participante fictício</label><input id="ace7TestName" maxlength="100" placeholder="Ex.: Jogador Teste 01"></div>
        <div style="display:flex;align-items:end"><button id="ace7TestAdd" disabled>Adicionar participante de teste</button></div>
      </div>
      <div style="display:flex;justify-content:space-between;align-items:center;gap:10px;margin-top:22px"><strong style="font-size:15px;color:#09264b">Participantes de teste</strong><button id="ace7TestRefresh" class="alt" style="margin:0">Atualizar</button></div>
      <div id="ace7TestList" style="margin-top:8px">Selecione um torneio.</div>
    </div>`;
    dashboard.appendChild(root);
    const $=id=>root.querySelector('#'+id);let tournamentId='',organizerId='';
    const opt=(v,t)=>{const o=document.createElement('option');o.value=v;o.textContent=t;return o;};
    function say(t,err=false){$('ace7TestMessage').textContent=t;$('ace7TestMessage').classList.toggle('error',err);}
    async function init(){
      const {data:sd,error:se}=await db.auth.getSession();if(se)throw se;
      const user=sd.session?.user;if(!user)throw new Error('Entre na conta do organizador.');
      const {data:profile,error:pe}=await db.from('organizer_profiles').select('id').eq('owner_user_id',user.id).maybeSingle();
      if(pe)throw pe;if(!profile)throw new Error('Perfil de organizador não encontrado.');
      organizerId=profile.id;
      const {data,error}=await db.from('ace7_tournaments').select('id,name,status').eq('organizer_id',organizerId).eq('status','draft').order('created_at',{ascending:false});
      if(error)throw error;
      $('ace7TestTournament').replaceChildren(opt('','Selecione um rascunho'));
      (data||[]).forEach(t=>$('ace7TestTournament').appendChild(opt(t.id,t.name+' · Rascunho')));
      say(data?.length?'Escolha o torneio para cadastrar participantes fictícios.':'Nenhum torneio em rascunho. Crie um torneio primeiro.');
    }
    async function loadCategories(){
      $('ace7TestCategory').replaceChildren(opt('','Todas as categorias'));$('ace7TestCategory').disabled=!tournamentId;
      if(!tournamentId)return;
      const {data,error}=await db.from('ace7_categories').select('id,name').eq('tournament_id',tournamentId).order('name');
      if(error)throw error;(data||[]).forEach(c=>$('ace7TestCategory').appendChild(opt(c.id,c.name)));
    }
    async function loadPeople(){
      if(!tournamentId){$('ace7TestList').textContent='Selecione um torneio.';return;}
      const {data,error}=await db.rpc('ace7_organizer_list_test_participants',{p_tournament_id:tournamentId});
      if(error)throw error;const list=$('ace7TestList');list.replaceChildren();
      if(!data?.length){list.textContent='Nenhum participante de teste cadastrado.';return;}
      data.filter(p=>!$('ace7TestCategory').value||p.category_id===$('ace7TestCategory').value||p.category_id===null).forEach(p=>{
        const row=document.createElement('div');row.className='person';const info=document.createElement('div');
        const name=document.createElement('strong');name.textContent=p.display_name;
        const tag=document.createElement('small');tag.textContent='TESTE · '+(p.category_id?'Vinculado à categoria selecionada':'Sem categoria específica');
        info.append(name,tag);const del=document.createElement('button');del.className='delete';del.textContent='Excluir teste';
        del.addEventListener('click',async()=>{if(!confirm('Excluir este participante fictício?'))return;del.disabled=true;try{const {error}=await db.rpc('ace7_organizer_delete_test_participant',{p_participant_id:p.id});if(error)throw error;await loadPeople();say('Participante de teste excluído.');}catch(e){say(e.message||'Falha ao excluir.',true);del.disabled=false;}});
        row.append(info,del);list.append(row);
      });
    }
    $('ace7TestTournament').addEventListener('change',async()=>{tournamentId=$('ace7TestTournament').value;try{await loadCategories();await loadPeople();$('ace7TestAdd').disabled=!tournamentId;say('Torneio selecionado. Cadastre participantes fictícios para homologação.');}catch(e){say(e.message||'Falha ao carregar torneio.',true);}});
    $('ace7TestCategory').addEventListener('change',()=>loadPeople().catch(e=>say(e.message,true)));
    $('ace7TestRefresh').addEventListener('click',()=>loadPeople().then(()=>say('Lista atualizada.')).catch(e=>say(e.message,true)));
    $('ace7TestAdd').addEventListener('click',async()=>{
      const name=$('ace7TestName').value.trim();if(name.length<2)return say('Informe um nome com pelo menos 2 caracteres.',true);
      const btn=$('ace7TestAdd');btn.disabled=true;btn.textContent='Salvando…';
      try{const {error}=await db.rpc('ace7_organizer_add_test_participant',{p_tournament_id:tournamentId,p_display_name:name,p_category_id:$('ace7TestCategory').value||null});if(error)throw error;$('ace7TestName').value='';await loadPeople();say('Participante de teste cadastrado. Nenhum atleta ou Elo real foi alterado.');}
      catch(e){say(e.message||'Não foi possível cadastrar.',true);}
      finally{btn.disabled=!tournamentId;btn.textContent='Adicionar participante de teste';}
    });
    init().catch(e=>say(e.message||'Falha ao iniciar homologação.',true));
    db.auth.onAuthStateChange((event)=>{if(event==='SIGNED_OUT'){tournamentId='';$('ace7TestTournament').replaceChildren(opt('','Entre na conta'));$('ace7TestList').textContent='Faça login para continuar.';$('ace7TestAdd').disabled=true;}});
  }
  boot();
})();