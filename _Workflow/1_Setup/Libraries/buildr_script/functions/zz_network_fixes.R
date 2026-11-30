# Routing options and reverse-flow netting for both raster implementations.
net_opt <- function(name, default) get0(name, envir = globalenv(), ifnotfound = default)

## -----------------------------------------------------------------------------
##    For reciprocal links a->b and b->a, keep the
##    direction with the larger flow_acc and set it to the difference; if equal,
##    both are removed. Added: every object that lost all its outflows this way
##    gets its largest original outflow a->b back and the opposite b->a is
##    removed (the water of b that flowed to a leaves through other outflows of
##    b). Restored connections are protected, so the procedure terminates.
## -----------------------------------------------------------------------------
net_reverse_connections <- function(connect_ids) {
  key  <- paste(connect_ids$id_from, connect_ids$id_to)
  rkey <- paste(connect_ids$id_to, connect_ids$id_from)
  j    <- match(rkey, key)
  has  <- !is.na(j)
  if (any(has)) {
    dup <- duplicated(key) | duplicated(key, fromLast = TRUE)
    if (any(dup[has]) || any(dup[j[has]])) stop('More than 1 row with a match found!')
  }
  fa <- connect_ids$flow_acc
  fb <- rep(NA_real_, length(fa)); fb[has] <- fa[j[has]]
  wins <- has & fa > fb
  fa_net <- fa; fa_net[wins] <- fa[wins] - fb[wins]
  keep <- !has | wins

  if (isTRUE(net_opt('buildr_fix_sinks', FALSE))) {
    protected <- rep(FALSE, length(fa))
    n_fixed <- 0
    repeat {
      has_out <- unique(connect_ids$id_from[keep])
      sinks <- setdiff(unique(connect_ids$id_from), has_out)
      if (!length(sinks)) break
      changed <- FALSE
      for (a in sinks) {
        rows <- which(connect_ids$id_from == a)
        rows <- rows[order(-fa[rows])]
        for (r in rows) {
          rv <- j[r]
          if (!is.na(rv) && protected[rv]) next
          keep[r] <- TRUE; protected[r] <- TRUE; fa_net[r] <- fa[r]
          if (!is.na(rv)) keep[rv] <- FALSE
          changed <- TRUE; n_fixed <- n_fixed + 1
          break
        }
      }
      if (!changed) break
    }
    cat('  [network fix] sink fix: outflow restored for', n_fixed, 'objects\n')
  }
  connect_ids$flow_acc <- fa_net
  connect_ids[keep, ]
}
