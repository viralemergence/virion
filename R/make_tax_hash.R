#' Makes hash based keys for use with taxonomy table
#' 
#' Takes Species:Class level information, hashes it, and adds the hash as an
#' id for both Hosts and Viruses
#' 
#' @param df 
#'
#' @return
#' @author collinschwantes
#' @export
make_tax_hash <- function(df) {

  df |>
    dplyr::mutate(HostTaxID = as.character(HostTaxID), #NA's cause a problem with str_c
                  VirusTaxID = as.character(VirusTaxID)) |>
    dplyr::mutate(dplyr::across(where(is.character), ~stringr::str_replace_na(string = .x,replacement = "")))|>
    dplyr::mutate(HostTaxHashID = stringr::str_c(Host,
                                                 HostGenus,
                                                 HostFamily,
                                                 HostOrder,
                                                 HostClass,
                                                 HostTaxID,
                                                 HostNCBIResolved,
                                                 sep = "|") |>
                    purrr::map_chr(rlang::hash)
    ) |>
    dplyr::mutate(VirusTaxHashID = stringr::str_c(Virus,
                                                  VirusGenus,
                                                  VirusFamily,
                                                  VirusOrder,
                                                  VirusClass,
                                                  VirusTaxID,
                                                  VirusNCBIResolved,
                                                  ICTVRatified,
                                                  sep = "|") |>
                    purrr::map_chr(rlang::hash))

}


make_tax_table <- function(df){
  host_tax <- df |>
    dplyr::select("TaxHashID" = HostTaxHashID,
                  "ScientificName" = Host,
                  "Genus" = HostGenus,
                  "Family" = HostFamily,
                  "Order" = HostOrder,
                  "Class" = HostClass,
                  "NCBITaxID" = HostTaxID,
                  "NCBIResolved" = HostNCBIResolved) |>
    dplyr::distinct(TaxHashID,.keep_all = TRUE)
  
  virus_tax <- df |>
    dplyr::select("TaxHashID" = VirusTaxHashID,
                  "ScientificName" = Virus,
                  "Genus" = VirusGenus,
                  "Family" = VirusFamily,
                  "Order" = VirusOrder,
                  "Class" = VirusClass,
                  "NCBITaxID" = VirusTaxID,
                  "NCBIResolved" = VirusNCBIResolved,
                  ICTVRatified
                  ) |>
    dplyr::distinct(TaxHashID,.keep_all = TRUE)
  
  out <- dplyr::bind_rows(host_tax,virus_tax) |>
    dplyr::distinct()
  
  return(out)
  
}

drop_tax_columns <- function(df){
  df |>
    select(-Host,
           -HostGenus,
           -HostFamily,
           -HostOrder,
           -HostClass,
           -HostTaxID,
           -HostNCBIResolved,
           -Virus,
           -VirusGenus,
           -VirusFamily,
           -VirusOrder,
           -VirusClass,
           -VirusTaxID,
           -VirusNCBIResolved,
           -ICTVRatified
           )
}

make_virion_tax_table <- function(...){

  # make the big table
  virion_tax_table  <- dplyr::bind_rows(...) |>
    dplyr::distinct() 
 
  # get the unique ncbi taxa ids
   
   NCBI_taxa_ids <- virion_tax_table |>
     dplyr::filter(NCBIResolved == TRUE) |>
     dplyr::distinct(NCBITaxID) |>
     dplyr::pull(NCBITaxID)
   
   # query NCBI for "NO_RANK" items - these are things like Dengue Virus 
   name_report_queries <- build_ncbi_name_report_queries(NCBI_taxa_ids,"NO_RANK")
   parallel_resp <- httr2::req_perform_parallel(name_report_queries,max_active = 5)
   resp_list <- parallel_resp |> 
     httr2::resps_data(\(resp){httr2::resp_body_json(resp)})
 
   # pull out the "no rank ids
   taxa_no_rank_ids <- purrr::map(resp_list, function(x){
     # identifies total_count
     if(is.numeric(x)){
       return(-999)
     }
     
     out <- purrr::map(x, function(y){
       df <- data.frame(tax_id = y$query[[1]], errors = "")
       if("errors" %in% names(y)){
         df$errors <- y$errors[[1]]$reason
       }
       return(df)
     }) |>
       purrr::list_rbind()
     
     return(out)
     
   }) |>
     purrr::keep(is.list) |>
     purrr::list_rbind()

   # taxa with errors
   not_recognized <- taxa_no_rank_ids |>
     dplyr::filter(errors != "") 
   
   if(nrow(not_recognized) > 0){
     
     tbl_text <- paste(capture.output(print(not_recognized, row.names = FALSE)), collapse = "\n")
     msg <- glue::glue("The following NCBI Taxa ids require review:
                       {tbl_text}")
     rlang::warn(msg)
   }
   
   # get no_rank level taxa ids with no errors
   good_taxa_ids <- taxa_no_rank_ids |>
     dplyr::filter(errors == "") |>
     dplyr::pull(tax_id)
   
   
   # pull species ids from related ids -- this is built into the query in the function atm
   good_id_queries <- build_ncbi_related_id_queries(good_taxa_ids)
   
   parallel_good_ids <- httr2::req_perform_parallel(good_id_queries,max_active = 5)
   
   resp_list_good_ids <- parallel_good_ids |> 
     httr2::resps_data(\(resp){httr2::resp_body_json(resp)})
   
   # pull all ids
   
   species_ids <- resp_list_good_ids |>
     purrr::list_flatten() |>
     as.character()
   
   # map no rank ids to species ids
   species_id_map <- data.frame(NCBITaxID = good_taxa_ids,NCBITaxID_species = species_ids)
   
   # replace no rank ids with species ids
   virion_tax_table_spp <- dplyr::left_join(virion_tax_table,species_id_map,by = "NCBITaxID") |>
     dplyr::mutate(NCBITaxID = dplyr::coalesce(NCBITaxID_species, NCBITaxID)) |>
     dplyr::select(-NCBITaxID_species) 
   
   # get ICTV names
   spp_names <- virion_tax_table_spp |>
     dplyr::filter(ICTVRatified == TRUE) |> # get only names ratified by ICTV
     dplyr::distinct(NCBITaxID, ScientificName) |> # get unique id name pairs 
     dplyr::rename("ICTV_NAME" = ScientificName) |>
     dplyr::mutate(ICTV_forced = TRUE)
   
   # force ICTV name into scientific name
   taxa_table_spp_ictv <- dplyr::left_join(virion_tax_table_spp, spp_names, "NCBITaxID") |>
     dplyr::mutate(ScientificName = dplyr::coalesce(ICTV_NAME, ScientificName)) |>
     dplyr::mutate(ICTVRatified = dplyr::coalesce(ICTV_forced, ICTVRatified)) |>
     dplyr::select(-ICTV_NAME,-ICTV_forced)
   
   return(taxa_table_spp_ictv)
    
}
