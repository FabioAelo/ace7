CREATE OR REPLACE FUNCTION public.ace7_elo_process_match(p_match_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_match public.ace7_matches%rowtype;
  v_ranking_type text;
  v_athlete1 uuid;
  v_athlete2 uuid;
  v_sets1 integer;
  v_sets2 integer;
  v_actual1 numeric(3,2);
  v_actual2 numeric(3,2);
  v_rating1 numeric(12,2);
  v_rating2 numeric(12,2);
  v_expected1 numeric(12,8);
  v_expected2 numeric(12,8);
  v_delta1 numeric(12,2);
  v_delta2 numeric(12,2);
  v_initial numeric(12,2);
  v_k numeric(8,2);
  v_scale numeric(8,2);
  v_scope text;
  v_group_id uuid;
BEGIN
  SELECT * INTO v_match FROM public.ace7_matches WHERE id=p_match_id FOR UPDATE;
  IF NOT FOUND OR v_match.status <> 'confirmed' OR v_match.confirmed_at IS NULL THEN RETURN; END IF;
  IF EXISTS (SELECT 1 FROM public.ace7_elo_excluded_matches x WHERE x.match_id=p_match_id)
     OR EXISTS (SELECT 1 FROM public.ace7_match_disputes d WHERE d.match_id=p_match_id AND d.status='open') THEN
    RETURN;
  END IF;
  v_ranking_type := CASE WHEN v_match.match_type='tournament' THEN 'competitive'
                         WHEN v_match.match_type='recreational' THEN 'recreational' END;
  IF v_ranking_type IS NULL THEN RAISE EXCEPTION 'Tipo de partida sem regra de ranking: %',v_match.match_type; END IF;
  IF v_match.format_code <> 'singles' THEN
    RAISE EXCEPTION 'A versão atual do Elo aceita somente partidas individuais.';
  END IF;
  -- Uma partida já processada só bloqueia novo processamento enquanto houver
  -- lançamento original sem estorno. Após contestação resolvida, uma nova geração é permitida.
  IF EXISTS (
    SELECT 1 FROM public.ace7_elo_ledger l
    WHERE l.match_id=p_match_id AND l.entry_type='match'
      AND NOT EXISTS (
        SELECT 1 FROM public.ace7_elo_ledger r
        WHERE r.entry_type='reversal' AND r.reverses_ledger_id=l.id
      )
  ) THEN RETURN; END IF;

  SELECT athlete_id INTO v_athlete1 FROM public.ace7_match_participants
   WHERE match_id=p_match_id AND side_no=1 AND participant_status='accepted';
  SELECT athlete_id INTO v_athlete2 FROM public.ace7_match_participants
   WHERE match_id=p_match_id AND side_no=2 AND participant_status='accepted';
  IF v_athlete1 IS NULL OR v_athlete2 IS NULL OR v_athlete1=v_athlete2 THEN
    RAISE EXCEPTION 'Partida confirmada precisa ter exatamente um atleta aceito em cada lado.';
  END IF;
  SELECT count(*) FILTER (WHERE side1_games>side2_games),
         count(*) FILTER (WHERE side2_games>side1_games)
    INTO v_sets1,v_sets2
    FROM public.ace7_match_score_sets WHERE match_id=p_match_id;
  IF coalesce(v_sets1,0)=coalesce(v_sets2,0) THEN
    RAISE EXCEPTION 'Placar sem vencedor: a partida não pode alterar o Elo.';
  END IF;
  IF v_sets1>v_sets2 THEN v_actual1:=1; v_actual2:=0;
  ELSE v_actual1:=0; v_actual2:=1; END IF;

  FOR v_scope,v_group_id IN
    SELECT 'local'::text,v_match.ranking_group_id
      WHERE v_match.ranking_scope='local' AND v_match.ranking_group_id IS NOT NULL
    UNION ALL
    SELECT 'ace7_open'::text,NULL::uuid
      WHERE v_match.ranking_scope IN ('local','ace7_open','intercommunity')
  LOOP
    SELECT initial_rating,k_factor,rating_scale INTO v_initial,v_k,v_scale
      FROM public.ace7_elo_sport_config
      WHERE sport_code=v_match.sport_code AND ranking_type=v_ranking_type AND ranking_scope=v_scope;
    IF NOT FOUND THEN
      SELECT initial_rating,k_factor,rating_scale INTO v_initial,v_k,v_scale
        FROM public.ace7_elo_config WHERE ranking_type=v_ranking_type AND ranking_scope=v_scope;
    END IF;
    IF v_initial IS NULL OR v_k IS NULL OR v_scale IS NULL THEN
      RAISE EXCEPTION 'Configuração Elo ausente para modalidade %, ranking % e escopo %.',
        v_match.sport_code,v_ranking_type,v_scope;
    END IF;
    INSERT INTO public.ace7_elo_ratings
      (athlete_id,sport_code,ranking_type,ranking_scope,ranking_group_id,rating)
    VALUES
      (v_athlete1,v_match.sport_code,v_ranking_type,v_scope,v_group_id,v_initial),
      (v_athlete2,v_match.sport_code,v_ranking_type,v_scope,v_group_id,v_initial)
    ON CONFLICT (
      athlete_id,sport_code,ranking_scope,ranking_type,
      (coalesce(ranking_group_id,'00000000-0000-0000-0000-000000000000'::uuid))
    ) DO NOTHING;
    PERFORM 1 FROM public.ace7_elo_ratings
      WHERE sport_code=v_match.sport_code AND ranking_type=v_ranking_type
        AND ranking_scope=v_scope AND ranking_group_id IS NOT DISTINCT FROM v_group_id
        AND athlete_id IN (v_athlete1,v_athlete2)
      ORDER BY athlete_id FOR UPDATE;
    SELECT rating INTO v_rating1 FROM public.ace7_elo_ratings
      WHERE athlete_id=v_athlete1 AND sport_code=v_match.sport_code
        AND ranking_type=v_ranking_type AND ranking_scope=v_scope
        AND ranking_group_id IS NOT DISTINCT FROM v_group_id;
    SELECT rating INTO v_rating2 FROM public.ace7_elo_ratings
      WHERE athlete_id=v_athlete2 AND sport_code=v_match.sport_code
        AND ranking_type=v_ranking_type AND ranking_scope=v_scope
        AND ranking_group_id IS NOT DISTINCT FROM v_group_id;
    v_expected1:=1/(1+power(10::numeric,(v_rating2-v_rating1)/v_scale));
    v_expected2:=1-v_expected1;
    v_delta1:=round(v_k*(v_actual1-v_expected1),2);
    v_delta2:=-v_delta1;
    INSERT INTO public.ace7_elo_ledger
      (match_id,athlete_id,opponent_athlete_id,sport_code,ranking_type,entry_type,
       rating_before,opponent_rating_before,expected_score,actual_score,k_factor,
       rating_change,rating_after,ranking_scope,ranking_group_id)
    VALUES
      (p_match_id,v_athlete1,v_athlete2,v_match.sport_code,v_ranking_type,'match',
       v_rating1,v_rating2,v_expected1,v_actual1,v_k,v_delta1,v_rating1+v_delta1,v_scope,v_group_id),
      (p_match_id,v_athlete2,v_athlete1,v_match.sport_code,v_ranking_type,'match',
       v_rating2,v_rating1,v_expected2,v_actual2,v_k,v_delta2,v_rating2+v_delta2,v_scope,v_group_id);
    UPDATE public.ace7_elo_ratings
      SET rating=rating+v_delta1,matches_played=matches_played+1,
          wins=wins+CASE WHEN v_actual1=1 THEN 1 ELSE 0 END,
          losses=losses+CASE WHEN v_actual1=0 THEN 1 ELSE 0 END,updated_at=now()
      WHERE athlete_id=v_athlete1 AND sport_code=v_match.sport_code
        AND ranking_type=v_ranking_type AND ranking_scope=v_scope
        AND ranking_group_id IS NOT DISTINCT FROM v_group_id;
    UPDATE public.ace7_elo_ratings
      SET rating=rating+v_delta2,matches_played=matches_played+1,
          wins=wins+CASE WHEN v_actual2=1 THEN 1 ELSE 0 END,
          losses=losses+CASE WHEN v_actual2=0 THEN 1 ELSE 0 END,updated_at=now()
      WHERE athlete_id=v_athlete2 AND sport_code=v_match.sport_code
        AND ranking_type=v_ranking_type AND ranking_scope=v_scope
        AND ranking_group_id IS NOT DISTINCT FROM v_group_id;
  END LOOP;
END;
$function$


CREATE OR REPLACE FUNCTION public.ace7_admin_resolve_match_dispute(p_match_id uuid, p_decision text, p_sets jsonb, p_resolution_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_admin uuid := auth.uid();
  v_match public.ace7_matches%rowtype;
  v_dispute public.ace7_match_disputes%rowtype;
  v_set_count integer;
  v_count integer;
  v_no integer := 0;
  v_wins1 integer := 0;
  v_wins2 integer := 0;
  r jsonb;
  a integer;
  b integer;
  ta integer;
  tb integer;
BEGIN
  IF v_admin IS NULL OR NOT coalesce(public.ace7_is_admin(),false) THEN
    RAISE EXCEPTION 'Acesso restrito à administração.' USING errcode='42501';
  END IF;
  IF p_decision NOT IN ('correct_result','uphold_result') THEN
    RAISE EXCEPTION 'Decisão administrativa inválida.';
  END IF;
  IF length(btrim(coalesce(p_resolution_note,''))) < 5 OR length(btrim(p_resolution_note)) > 2000 THEN
    RAISE EXCEPTION 'Informe uma justificativa entre 5 e 2000 caracteres.';
  END IF;

  SELECT * INTO v_match FROM public.ace7_matches WHERE id=p_match_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Partida não encontrada.'; END IF;
  IF v_match.status <> 'disputed' THEN RAISE EXCEPTION 'A partida não está contestada.'; END IF;

  SELECT * INTO v_dispute FROM public.ace7_match_disputes
    WHERE match_id=p_match_id AND status='open'
    ORDER BY created_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Não existe contestação aberta para esta partida.'; END IF;
  IF (SELECT count(*) FROM public.ace7_match_participants
      WHERE match_id=p_match_id AND participant_status='accepted') <> 2 THEN
    RAISE EXCEPTION 'A partida precisa ter exatamente dois atletas aceitos para ser homologada.';
  END IF;

  IF p_decision='correct_result' THEN
    IF p_sets IS NULL OR jsonb_typeof(p_sets)<>'array' THEN
      RAISE EXCEPTION 'Informe o novo placar em formato de lista de sets.';
    END IF;
    v_set_count:=jsonb_array_length(p_sets);
    IF (v_match.set_count=1 AND v_set_count<>1)
       OR (v_match.set_count=2 AND v_set_count<>2)
       OR (v_match.set_count=3 AND v_set_count NOT BETWEEN 2 AND 3) THEN
      RAISE EXCEPTION 'Quantidade de sets incompatível com o formato da partida.';
    END IF;
    DELETE FROM public.ace7_match_score_sets WHERE match_id=p_match_id;
    FOR r IN SELECT value FROM jsonb_array_elements(p_sets) LOOP
      v_no:=v_no+1;
      a:=(r->>'side1_games')::integer;
      b:=(r->>'side2_games')::integer;
      ta:=nullif(r->>'tiebreak_side1','')::integer;
      tb:=nullif(r->>'tiebreak_side2','')::integer;
      IF a=b OR a<0 OR b<0 OR a>7 OR b>7 THEN RAISE EXCEPTION 'Placar do set inválido.'; END IF;
      IF NOT ((greatest(a,b)=6 AND least(a,b)<=4)
        OR (greatest(a,b)=7 AND least(a,b)=5)
        OR (greatest(a,b)=7 AND least(a,b)=6 AND ta IS NOT NULL AND tb IS NOT NULL
          AND ((a>b AND ta>=7 AND ta-tb>=2) OR (b>a AND tb>=7 AND tb-ta>=2)))) THEN
        RAISE EXCEPTION 'Set % inválido. Use 6-x (x até 4), 7-5 ou 7-6 com tie-break válido.',v_no;
      END IF;
      IF a>b THEN v_wins1:=v_wins1+1; ELSE v_wins2:=v_wins2+1; END IF;
      INSERT INTO public.ace7_match_score_sets
        (match_id,set_no,side1_games,side2_games,tiebreak_side1,tiebreak_side2)
      VALUES(p_match_id,v_no,a,b,ta,tb);
    END LOOP;
    IF (v_match.set_count=1 AND NOT (v_wins1=1 OR v_wins2=1))
      OR (v_match.set_count=2 AND v_wins1+v_wins2<>2)
      OR (v_match.set_count=3 AND NOT ((v_wins1=2 AND v_wins2<=1) OR (v_wins2=2 AND v_wins1<=1))) THEN
      RAISE EXCEPTION 'O placar não corresponde ao formato de sets da partida.';
    END IF;
  END IF;

  UPDATE public.ace7_match_disputes
    SET status=CASE WHEN p_decision='correct_result' THEN 'resolved' ELSE 'rejected' END,
        resolution_note=btrim(p_resolution_note),resolved_by=v_admin,resolved_at=now()
    WHERE id=v_dispute.id;

  UPDATE public.ace7_matches
    SET status='confirmed',confirmed_at=now(),
        result_submitted_by=v_admin,result_submitted_at=now()
    WHERE id=p_match_id;

  INSERT INTO public.ace7_match_events(match_id,actor_user_id,event_type,event_data)
  VALUES(p_match_id,v_admin,'admin_dispute_resolved',
    jsonb_build_object('dispute_id',v_dispute.id,'decision',p_decision,
      'resolution_note',btrim(p_resolution_note),'sets',CASE WHEN p_decision='correct_result' THEN p_sets ELSE NULL END));

  RETURN jsonb_build_object('success',true,'match_id',p_match_id,
    'dispute_id',v_dispute.id,'decision',p_decision,'status','confirmed');
END;
$function$


REVOKE ALL ON FUNCTION public.ace7_admin_resolve_match_dispute(uuid,text,jsonb,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.ace7_admin_resolve_match_dispute(uuid,text,jsonb,text) FROM anon;
GRANT EXECUTE ON FUNCTION public.ace7_admin_resolve_match_dispute(uuid,text,jsonb,text) TO authenticated;
