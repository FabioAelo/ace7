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
  IF p_decision IS NULL OR p_decision NOT IN ('correct_result','uphold_result') THEN
    RAISE EXCEPTION 'Decisão administrativa inválida.';
  END IF;
  IF length(btrim(coalesce(p_resolution_note,''))) < 5 OR length(btrim(p_resolution_note)) > 2000 THEN
    RAISE EXCEPTION 'Informe uma justificativa entre 5 e 2000 caracteres.';
  END IF;

  SELECT * INTO v_match FROM public.ace7_matches WHERE id=p_match_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Partida não encontrada.'; END IF;
  IF v_match.status <> 'disputed' THEN RAISE EXCEPTION 'A partida não está contestada.'; END IF;
  IF v_match.sport_code <> 'tennis' THEN RAISE EXCEPTION 'A resolução com edição de placar está disponível inicialmente apenas para tênis.'; END IF;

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
