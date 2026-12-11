#' Create NCBI Asscession Data
#' 
#' NCBI Accession Data in a nice table.
#' 
#' This function is necessary because NCBI accession data significantly increase
#' the size of the final data object.
#' 
#' @param viron_unique Data.frame Cleaned and unique virion records
#'
#' @return Data.frame. Rollup of NCBI accession numbers for each AssocID  
#' @author collinschwantes
#' @export
get_ncbi_accession_numbers <- function(viron_unique) {

  out <- viron_unique |>
    dplyr::select(AssocID, NCBIAccession) |>
    dplyr::group_by(AssocID) |>
    dplyr::summarise(NCBIAccession = stringr::str_flatten(string = NCBIAccession,collapse = ",")) |>
    dplyr::ungroup()
    

  return(out)
}



#' Build list of NCBI name report queries
#'
#' @param NCBI_taxa_ids Character. Vector of IDS
#' @param ranks Character. Rank value permitted by NCBI taxonomy API.
#' See https://www.ncbi.nlm.nih.gov/datasets/docs/v2/api/rest-api/#get-/taxonomy/taxon/-taxons-/name_report.
#'
#' @returns List of queries to be run with httr2.r-lib.org/reference/req_perform_parallel.html
#' @export
#'
#' @examples
build_ncbi_name_report_queries <- function(NCBI_taxa_ids, ranks){
  
  index_chunks <- chunk_index_positions(1, length(NCBI_taxa_ids), by = 500)
  
  query_list <- purrr::map2(index_chunks$from,index_chunks$to, function(x,y){
    id_500 <- NCBI_taxa_ids[x:y] |>
      paste(collapse = ",") |>
      URLencode(reserved = TRUE)
    
    req <- httr2::request("https://api.ncbi.nlm.nih.gov/datasets/v2/taxonomy/taxon/") |>
      httr2::req_url_path_append(id_500) |>
      httr2::req_url_path_append("name_report") |>
      httr2::req_url_query(ranks = ranks) |>
      httr2::req_headers(Accept = "application/json") |>
      httr2::req_throttle(capacity = 5,fill_time_s = 1)
    
    return(req)
  })
  
}



#' Build NCBI Related ID queries for parallel queries
#'
#'
#' @param NCBI_taxa_ids Character. Vector of ids
#'
#' @returns List. List of httr2 queries
#' @export
#'
#' @examples
build_ncbi_related_id_queries <- function(NCBI_taxa_ids){
  
  query_list <- purrr::map(NCBI_taxa_ids, function(x){
    
    req <- httr2::request("https://api.ncbi.nlm.nih.gov/datasets/v2/taxonomy/taxon/") |>
      httr2::req_url_path_append(x) |>
      httr2::req_url_path_append("related_ids") |>
      httr2::req_url_query(include_lineage = "true",
                           ranks="SPECIES") |>
      httr2::req_headers(Accept = "application/json") |>
      httr2::req_throttle(capacity = 5,fill_time_s = 1)
    
    return(req)
  })
  
  return(query_list)
  
}




#' Make bins based on index positions
#'
#' @param from Numeric. starting number
#' @param to Numeric. ending number
#' @param by Numeric. Bin size.
#'
#' @returns data.frame with positions
#' @export
#'
#' @examples
chunk_index_positions <- function(from, to, by){
  pos1 <- seq(from,to,by,)
  pos2 <- (pos1-1) + by
  
  # replace the last value in pos2 if too large
  if(max(pos2) > to){
    # replace with to value
    pos2[length(pos2)] <- to
  }
  
  out <- data.frame(from = pos1, to = pos2)
  
  return(out)
}


#' Get species taxa ids if they exist for NCBI taxa
#'
#' @param julia_tax_table 
#'
#' @returns
#' @export
#'
#' @examples
get_species_taxa_ids <- function(julia_tax_table){
 
  no_rank_ids <- julia_tax_table |>
    dplyr::filter(Rank == "no rank") |>
    dplyr::pull(TaxId)
  
  # pull species ids from related ids -- this is built into the query in the function atm
  no_rank_id_queries <- build_ncbi_related_id_queries(no_rank_ids)
  
  parallel_no_rank_ids <- httr2::req_perform_parallel(no_rank_id_queries,max_active = 5)
  
  resp_list_no_rank_ids <- parallel_no_rank_ids |> 
    httr2::resps_data(\(resp){httr2::resp_body_json(resp)})
  
  # pull all ids
  
  species_ids <- resp_list_no_rank_ids |>
    purrr::list_flatten() |>
    as.character()
  
  # map no rank ids to species ids
  species_id_map <- data.frame(TaxId = no_rank_ids,TaxId_species = as.double(species_ids))
  
  # replace no rank ids with species ids
  julia_tax_table_spp <- dplyr::left_join(julia_tax_table,species_id_map,by = "TaxId") |>
    dplyr::mutate(TaxId = dplyr::coalesce(TaxId_species, TaxId)) |>
    dplyr::select(-TaxId_species) 
  
  return(julia_tax_table_spp)
}
