FROM scratch AS dump
ADD --chmod=644 https://dumps.repology.org/repology-database-dump-latest.sql.zst /repology-database-dump-latest.sql.zst

FROM opensuse/tumbleweed:latest AS db

RUN zypper --non-interactive install postgresql17 postgresql17-libversion postgresql17-contrib zstd
RUN mkdir -p /var/run/postgresql && chown -R postgres /var/run/postgresql

USER postgres
RUN /usr/lib/postgresql17/bin/initdb --encoding=UTF8 -D /var/lib/pgsql/data
ENV PGDATA=/var/lib/pgsql/data

# Bind Mount saves us disk usage
RUN --mount=type=bind,from=dump,source=/repology-database-dump-latest.sql.zst,target=/tmp/repology-database-dump-latest.sql.zst \
	pg_ctl --wait --mode immediate -D /var/lib/pgsql/data start -o "-F -c 'wal_level=minimal' -c 'max_wal_senders=0' -c 'max_replication_slots=0'" && \
	psql -c "CREATE DATABASE repology encoding='UTF8'" && \
	psql -c "CREATE USER repology WITH PASSWORD 'repology'" && \
	psql --dbname repology -c "CREATE EXTENSION pg_trgm" && \
	psql --dbname repology -c "CREATE EXTENSION libversion" && \
	echo "host    all             all             0.0.0.0/0            trust" >> /var/lib/pgsql/data/pg_hba.conf && \
	zstd -dc /tmp/repology-database-dump-latest.sql.zst | psql --dbname repology -v ON_ERROR_STOP=1 && \
	psql --dbname repology -c "GRANT CREATE, USAGE ON SCHEMA repology TO repology" && \
	psql --dbname repology -c "GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA repology TO repology" && \
	psql --dbname repology -c "ALTER DATABASE repology SET search_path = repology, public" && \
	pg_ctl --wait --mode fast -D /var/lib/pgsql/data stop

CMD postgres -c "listen_addresses=*" -D /var/lib/pgsql/data
EXPOSE 5432

# takes a long time to start: 4 CPUs, 8G RAM --> 370s
HEALTHCHECK --interval=10s --timeout=3s --start-period=480s --retries=3 CMD pg_isready

FROM db AS test
RUN pg_ctl --wait -D /var/lib/pgsql/data start && \
	for user in postgres repology; do \
		psql --username "$user" --dbname repology -v ON_ERROR_STOP=1 \
			-c "SELECT 'packages'::regclass, 'metapackages'::regclass, 'repositories'::regclass, version_compare2('1.0', '1.1')" || exit 1; \
	done && \
	pg_ctl --wait --mode fast -D /var/lib/pgsql/data stop
