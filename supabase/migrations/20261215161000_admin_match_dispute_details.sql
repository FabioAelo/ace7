CREATE OR REPLACE FUNCTION public.ace7_admin_get_match_dispute(p_match_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE v_match public.ace7_matches%rowtype; v_disputes jsonb; v_sets jsonb;
BEGIN
  IF NOT coalesce(public.ace7_is_admin(),false) THEN
    RAISE EXCEPTION 'Acesso restrito à administração.' USING errcode='42501';
  END IF;
  SELECT * INTO v_match FROM public.ace7_matches WHERE id=p_match_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Partida não encontrada.'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',d.id,'reason',d.reason,'status',d.status,'created_at',d.created_at,'resolution_note',d.resolution_note) ORDER BY d.created_at DESC),'[]'::jsonb)
    INTO v_disputes FROM public.ace7_match_disputes d WHERE d.match_id=p_match_id;
  SELECT coalesce(jsonb_agg(jsonb_build_object('set_no',s.set_no,'side1_games',s.side1_games,'side2_games',s.side2_games,'tiebreak_side1',s.tiebreak_side1,'tiebreak_side2',s.tiebreak_side2) ORDER BY s.set_no),'[]'::jsonb)
    INTO v_sets FROM public.ace7_match_score_sets s WHERE s.match_id=p_match_id;
  RETURN jsonb_build_object('match_id',v_match.id,'status',v_match.status,'sport_code',v_match.sport_code,
    'set_count',v_match.set_count,'format_code',v_match.format_code,
    'participants',(SELECT coalesce(jsonb_agg(jsonb_build_object('name',a.full_name,'side_no',mp.side_no) ORDER BY mp.side_no,a.full_name),'[]'::jsonb)
      FROM public.ace7_match_participants mp JOIN public.ace7_athletes a ON a.id=mp.athlete_id
      WHERE mp.match_id=p_match_id AND mp.participant_status='accepted'),
    'disputes',v_disputes,'sets',v_sets);
END;
$function$;
REVOKE ALL ON FUNCTION public.ace7_admin_get_match_dispute(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.ace7_admin_get_match_dispute(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.ace7_admin_get_match_dispute(uuid) TO authenticated;
