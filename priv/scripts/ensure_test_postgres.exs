port = 5432
data_dir = Path.expand("../../.ki_test_pg", __DIR__)
log_file = Path.join(data_dir, "postgres.log")

pg_ctl_candidates = [
  System.find_executable("pg_ctl"),
  "C:/Users/Talal/.codex/tools/postgresql-17.10-1/pgsql/bin/pg_ctl.exe",
  "C:/Program Files/PostgreSQL/17/bin/pg_ctl.exe"
] |> Enum.reject(&is_nil/1)

initdb_candidates = [
  System.find_executable("initdb"),
  "C:/Users/Talal/.codex/tools/postgresql-17.10-1/pgsql/bin/initdb.exe",
  "C:/Program Files/PostgreSQL/17/bin/initdb.exe"
] |> Enum.reject(&is_nil/1)

psql_candidates = [
  System.find_executable("psql"),
  "C:/Users/Talal/.codex/tools/postgresql-17.10-1/pgsql/bin/psql.exe",
  "C:/Program Files/PostgreSQL/17/bin/psql.exe"
] |> Enum.reject(&is_nil/1)

find_existing = fn candidates ->
  Enum.find(candidates, fn candidate ->
    candidate && File.exists?(candidate)
  end)
end

pg_ctl = find_existing.(pg_ctl_candidates)
initdb = find_existing.(initdb_candidates)
psql = find_existing.(psql_candidates)

unless pg_ctl && initdb && psql do
  raise("Postgres tools are required for KI tests. Missing one of pg_ctl, initdb, or psql.")
end

System.put_env("PGPASSWORD", "postgres")

postgres_ready? = fn ->
  case System.cmd(psql, [
    "-h", "127.0.0.1",
    "-p", Integer.to_string(port),
    "-U", "postgres",
    "-d", "postgres",
    "-c", "select 1"
  ], stderr_to_stdout: true) do
    {_output, 0} -> true
    _ -> false
  end
end

if postgres_ready?.() do
  IO.puts("KI test Postgres already running on localhost:#{port}")
else
  File.mkdir_p!(data_dir)

  unless File.exists?(Path.join(data_dir, "PG_VERSION")) do
    {output, status} = System.cmd(initdb, [
      "-D", data_dir,
      "-U", "postgres",
      "-A", "trust",
      "-E", "UTF8"
    ], stderr_to_stdout: true)

    if status != 0 do
      raise("Could not initialize KI test Postgres:\n#{output}")
    end
  end

  {output, status} = System.cmd(pg_ctl, [
    "-D", data_dir,
    "-l", log_file,
    "-o", "-p #{port} -h 127.0.0.1",
    "-w",
    "start"
  ], stderr_to_stdout: true)

  if status != 0 && !postgres_ready?.() do
    raise("Could not start KI test Postgres:\n#{output}")
  end

  IO.puts("KI test Postgres running on localhost:#{port}")
end
