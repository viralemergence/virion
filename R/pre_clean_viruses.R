#' Clean predict viruses
#'
#' The predict data were hand curated but the taxonomy and accepted scienitific
#' names for viruses are dynamic.
#' 
#' This function does not overwrite manual curation unless a virus can be 
#' resolved in the NCBI taxonomy by the jvdict function. 
#' 
#'
#'
#' @param predict_all_formatted_hosts_clean data.frame Predict data with cleaned hosts
#' @param predict_virus_table data.frame Virus taxonomic table from jvdict
#' @return data.frame Cleaned virus data.frame
#' @author collinschwantes
#' @export
pre_clean_viruses <- function(predict_all_formatted_hosts_clean,
                              predict_virus_table) {

  predict_all_formatted <- predict_all_formatted_hosts_clean |>
    dplyr::mutate(Join = dplyr::coalesce(Virus, VirusOriginal)) |>
    dplyr::mutate(Join = stringr::str_to_sentence(Join))
  
  # since the data is partially curated (as of 2022?), we only want
  # NCBI resolved info
  viruses_resolved <- predict_virus_table |>
    dplyr::filter(VirusNCBIResolved)
  
  ## replace values in existing table with updated NCBI values
  # give me all rows that match viruses_resolved
  df_resolved <- dplyr::semi_join(predict_all_formatted, 
                                  viruses_resolved["VirusOriginal"],
                                  by = c("Join" = "VirusOriginal"))
  # drop virus cols
  df_resolved_no_virus <- df_resolved |>
    dplyr::select(-dplyr::contains("Virus"))
  # add virus cols from viruses resolved
  df_resolved_viruses <- dplyr::left_join(df_resolved_no_virus,viruses_resolved,by = c("Join" = "VirusOriginal")) |>
    dplyr::select(-Join)
  df_resolved_viruses$VirusOriginal <- df_resolved$VirusOriginal
  
  
  ### drop outdated rows from full data 
  df_unresolved <- dplyr::anti_join(predict_all_formatted, 
                   viruses_resolved["VirusOriginal"],
                   by = c("Join" = "VirusOriginal")) |>
    dplyr::select(-Join)
  
  ## add rows from updated data
  df_out <- rbind(df_unresolved,df_resolved_viruses) |>
    dplyr::mutate(Virus = stringr::str_to_sentence(Virus)) |>
    dplyr::mutate_at(c("Host", "HostGenus", "HostFamily", "HostOrder", 
                       "HostClass","Virus", "VirusGenus", "VirusFamily", 
                       "VirusOrder", "VirusClass"),
                     tolower)

  return(df_out)
}
