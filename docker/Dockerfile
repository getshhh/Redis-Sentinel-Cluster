FROM redis:7-alpine

RUN apk add --no-cache bash tzdata su-exec

COPY entrypoint.sh /usr/local/bin/redis-entrypoint.sh
RUN chmod +x /usr/local/bin/redis-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/redis-entrypoint.sh"]

