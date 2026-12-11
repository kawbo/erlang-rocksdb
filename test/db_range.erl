%%%-------------------------------------------------------------------
%%% @author benoitc
%%% @copyright (C) 2017-2020, Benoit Chesneau
%%% @doc
%%%
%%% @end
%%% Created : 28. Aug 2017 20:39
%%%-------------------------------------------------------------------
-module(db_range).
-author("benoitc").

%% API
-include_lib("eunit/include/eunit.hrl").


delete_range_test() ->
  rocksdb_test_util:rm_rf("ltest"),  % NOTE
  {ok, Ref} = rocksdb:open("ltest", [{create_if_missing, true}]),
  try
    rocksdb:put(Ref, <<"a">>, <<"1">>, []),
    rocksdb:put(Ref, <<"b">>, <<"2">>, []),
    rocksdb:put(Ref, <<"c">>, <<"3">>, []),
    rocksdb:put(Ref, <<"d">>, <<"4">>, []),
    rocksdb:put(Ref, <<"e">>, <<"5">>, []),

    ok = rocksdb:delete_range(Ref, <<"b">>, <<"e">>, []),

    [<<"a">>, <<"e">>] = lists:reverse(
      rocksdb_test_util:fold_keys(
        Ref,
        fun(K, Acc) -> [K | Acc] end,
        [],
        []
      )
    )
  after
    rocksdb:close(Ref),
    rocksdb:destroy("ltest", []),
    rocksdb_test_util:rm_rf("ltest")
  end.

cf_delete_range_test() ->
  rocksdb_test_util:rm_rf("ltest"), %% NOTE
  {ok, Ref} = rocksdb:open("ltest", [{create_if_missing, true}]),
  {ok, TestH} = rocksdb:create_column_family(Ref, "test", []),
  try
    rocksdb:put(Ref, TestH, <<"a">>, <<"1">>, []),
    rocksdb:put(Ref, TestH, <<"b">>, <<"2">>, []),
    rocksdb:put(Ref, TestH, <<"c">>, <<"3">>, []),
    rocksdb:put(Ref, TestH, <<"d">>, <<"4">>, []),
    rocksdb:put(Ref, TestH, <<"e">>, <<"5">>, []),

    ok = rocksdb:delete_range(Ref, TestH, <<"b">>, <<"e">>, []),

    [<<"a">>, <<"e">>] = lists:reverse(
      rocksdb_test_util:fold_keys(
        Ref,
        TestH,
        fun(K, Acc) -> [K | Acc] end,
        [],
        []
      )
    )
  after
    rocksdb:close(Ref),
    rocksdb:destroy("ltest", []),
    rocksdb_test_util:rm_rf("ltest")

  end.


files_in_range_db(Path) ->
  rocksdb_test_util:rm_rf(Path),
  {ok, Ref, [_Default, Cf]} = rocksdb:open(
    Path,
    [{create_if_missing, true}, {create_missing_column_families, true}],
    [{"default", []}, {"t", files_in_range_cf_opts()}]
  ),
  Value = crypto:strong_rand_bytes(1000),
  [ok = rocksdb:put(Ref, Cf, <<I:64>>, Value, []) || I <- lists:seq(1, 20000)],
  ok = rocksdb:flush(Ref, Cf, [{wait, true}]),
  ok = rocksdb:compact_range(Ref, Cf, undefined, undefined, [{bottommost_level_compaction, force}]),
  {Ref, Cf}.

files_in_range_cf_opts() ->
  [{target_file_size_base, 65536}, {disable_auto_compactions, true}].

close_files_in_range_db(Ref, Path) ->
  rocksdb:close(Ref),
  rocksdb:destroy(Path, []),
  rocksdb_test_util:rm_rf(Path).

first_key(Ref, Cf) ->
  {ok, It} = rocksdb:iterator(Ref, Cf, []),
  {ok, <<Key:64>>, _} = rocksdb:iterator_move(It, first),
  ok = rocksdb:iterator_close(It),
  Key.

sst_files(Path) ->
  length(filelib:wildcard(filename:join(Path, "*.sst"))).

delete_files_in_range_test() ->
  Path = "dfr_test",
  {Ref, Cf} = files_in_range_db(Path),
  try
    FilesBefore = sst_files(Path),
    [SizeBefore] = rocksdb:get_approximate_sizes(Ref, Cf, [{<<0:64>>, <<20001:64>>}], include_files),
    ok = rocksdb:delete_files_in_range(Ref, Cf, <<0:64>>, <<10000:64>>, false),
    [SizeAfter] = rocksdb:get_approximate_sizes(Ref, Cf, [{<<0:64>>, <<20001:64>>}], include_files),
    ?assert(sst_files(Path) < FilesBefore),
    ?assert(SizeAfter < SizeBefore),
    FirstKeyAfterFileDrop = first_key(Ref, Cf),
    ?assert(FirstKeyAfterFileDrop > 1),
    ?assert(FirstKeyAfterFileDrop =< 10000),
    ok = rocksdb:delete_range(Ref, Cf, <<0:64>>, <<10000:64>>, []),
    ?assertEqual(10000, first_key(Ref, Cf)),
    ?assertError(badarg, rocksdb:delete_files_in_range(Ref, Cf, <<0:64>>, <<1:64>>, 'not_a_boolean'))
  after
    close_files_in_range_db(Ref, Path)
  end.

delete_files_in_range_undefined_bounds_test() ->
  Path = "dfr_undefined_test",
  {Ref, Cf} = files_in_range_db(Path),
  try
    ok = rocksdb:delete_files_in_range(Ref, Cf, undefined, undefined, true),
    ?assertEqual(0, sst_files(Path))
  after
    close_files_in_range_db(Ref, Path)
  end.

compact_range_with_undefined_bounds_compacts_whole_column_family_test() ->
  Path = "compact_undefined_test",
  rocksdb_test_util:rm_rf(Path),
  {ok, Ref, [_Default, Cf]} = rocksdb:open(
    Path,
    [{create_if_missing, true}, {create_missing_column_families, true}],
    [{"default", []}, {"t", []}]
  ),
  try
    [ok = rocksdb:put(Ref, Cf, <<I:64>>, <<"v">>, []) || I <- lists:seq(1, 1000)],
    ok = rocksdb:flush(Ref, Cf, [{wait, true}]),
    ?assertEqual({ok, <<"1">>}, rocksdb:get_property(Ref, Cf, <<"rocksdb.num-files-at-level0">>)),
    ok = rocksdb:compact_range(Ref, Cf, undefined, undefined, []),
    ?assertEqual({ok, <<"0">>}, rocksdb:get_property(Ref, Cf, <<"rocksdb.num-files-at-level0">>))
  after
    close_files_in_range_db(Ref, Path)
  end.

get_approximate_sizes_for_column_family_test() ->
  Path = "approximate_sizes_cf_test",
  {Ref, Cf} = files_in_range_db(Path),
  try
    [Whole, Half] = rocksdb:get_approximate_sizes(Ref, Cf, [{<<0:64>>, <<20001:64>>}, {<<0:64>>, <<10000:64>>}], include_files),
    ?assert(Whole > 0),
    ?assert(Half > 0),
    ?assert(Half < Whole)
  after
    close_files_in_range_db(Ref, Path)
  end.

delete_files_in_range_on_read_only_db_test() ->
  Path = "dfr_read_only_test",
  {Ref, _Cf} = files_in_range_db(Path),
  ok = rocksdb:close(Ref),
  FilesBefore = sst_files(Path),
  {ok, Ro, [_RoDefault, RoCf]} = rocksdb:open_readonly(
    Path, [], [{"default", []}, {"t", files_in_range_cf_opts()}]
  ),
  try
    ?assertMatch({error, _}, rocksdb:delete_files_in_range(Ro, RoCf, undefined, undefined, true)),
    ?assertMatch({error, _}, rocksdb:delete_files_in_range(Ro, undefined, undefined, true)),
    ?assertEqual(FilesBefore, sst_files(Path)),
    ?assertEqual(1, first_key(Ro, RoCf))
  after
    close_files_in_range_db(Ro, Path)
  end.

delete_files_in_range_rejects_column_family_of_another_db_test() ->
  PathA = "dfr_owner_a_test",
  PathB = "dfr_owner_b_test",
  {RefA, _CfA} = files_in_range_db(PathA),
  {RefB, CfB} = files_in_range_db(PathB),
  try
    FilesB = sst_files(PathB),
    ?assertError(badarg, rocksdb:delete_files_in_range(RefA, CfB, undefined, undefined, true)),
    ?assertEqual(FilesB, sst_files(PathB)),
    ?assertEqual(1, first_key(RefB, CfB))
  after
    close_files_in_range_db(RefA, PathA),
    close_files_in_range_db(RefB, PathB)
  end.

delete_range_on_optimistic_transaction_db_test() ->
  Path = "delete_range_otx_test",
  rocksdb_test_util:rm_rf(Path),
  {ok, Ref, [_Default, Cf]} = rocksdb:open_optimistic_transaction_db(
    Path,
    [{create_if_missing, true}, {create_missing_column_families, true}],
    [{"default", []}, {"t", []}]
  ),
  try
    assert_delete_range_needs_skip_concurrency_control(Ref, Cf)
  after
    close_files_in_range_db(Ref, Path)
  end.

delete_range_on_pessimistic_transaction_db_test() ->
  Path = "delete_range_ptx_test",
  rocksdb_test_util:rm_rf(Path),
  {ok, Ref, [_Default, Cf]} = rocksdb:open_pessimistic_transaction_db(
    Path,
    [{create_if_missing, true}, {create_missing_column_families, true}],
    [{"default", []}, {"t", []}]
  ),
  try
    assert_delete_range_needs_skip_concurrency_control(Ref, Cf)
  after
    close_files_in_range_db(Ref, Path)
  end.

delete_range_ignores_skip_concurrency_control_on_plain_db_test() ->
  Path = "delete_range_plain_skip_test",
  rocksdb_test_util:rm_rf(Path),
  {ok, Ref, [_Default, Cf]} = rocksdb:open(
    Path,
    [{create_if_missing, true}, {create_missing_column_families, true}],
    [{"default", []}, {"t", []}]
  ),
  try
    [ok = rocksdb:put(Ref, Cf, <<I:64>>, <<"v">>, []) || I <- lists:seq(1, 1000)],
    ok = rocksdb:delete_range(Ref, Cf, <<0:64>>, <<500:64>>, [{skip_concurrency_control, true}]),
    ?assertEqual(not_found, rocksdb:get(Ref, Cf, <<499:64>>, [])),
    ?assertEqual({ok, <<"v">>}, rocksdb:get(Ref, Cf, <<500:64>>, []))
  after
    close_files_in_range_db(Ref, Path)
  end.

assert_delete_range_needs_skip_concurrency_control(Ref, Cf) ->
  [ok = rocksdb:put(Ref, Cf, <<I:64>>, <<"v">>, []) || I <- lists:seq(1, 1000)],
  ?assertMatch({error, _}, rocksdb:delete_range(Ref, Cf, <<0:64>>, <<500:64>>, [])),
  ?assertMatch({error, _}, rocksdb:delete_range(Ref, Cf, <<0:64>>, <<500:64>>, [{skip_concurrency_control, false}])),
  ?assertEqual({ok, <<"v">>}, rocksdb:get(Ref, Cf, <<1:64>>, [])),
  ok = rocksdb:delete_range(Ref, Cf, <<0:64>>, <<500:64>>, [{skip_concurrency_control, true}]),
  ?assertEqual(not_found, rocksdb:get(Ref, Cf, <<1:64>>, [])),
  ?assertEqual(not_found, rocksdb:get(Ref, Cf, <<499:64>>, [])),
  ?assertEqual({ok, <<"v">>}, rocksdb:get(Ref, Cf, <<500:64>>, [])).
