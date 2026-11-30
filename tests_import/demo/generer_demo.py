import random, datetime
random.seed(2027)
H="N° dossier assureur;Type de mandat;Priorité;Nom;Prénom;Téléphone mobile;Téléphone fixe;Email;Adresse;Complément d'adresse;Code postal;Ville;Type de lieu;Type de résidence;Étage;Code d'entrée;Type de sinistre;Type de défaut;Pièces concernées;Surfaces concernées;Revêtements;Appareils;Installations;Symptômes;Description;Prérequis;Date prévue;Créneau 1;Créneau 2;Créneau 3;Nom contact secondaire;Prénom contact secondaire;Mobile contact secondaire;Fixe contact secondaire;Alerte SMS;Alerte email;Commentaires"
addr=[("15 rue de la Roquette","75011","Paris"),("62 boulevard Voltaire","75011","Paris"),("9 rue Lepic","75018","Paris"),("31 rue du Faubourg Saint-Denis","75010","Paris"),("4 rue Mouffetard","75005","Paris"),("88 avenue de Saint-Ouen","75017","Paris"),("23 rue de Belleville","75020","Paris"),("140 rue de Rennes","75006","Paris"),("7 place de la République","93100","Montreuil"),("19 avenue Jean Jaurès","92130","Issy-les-Moulineaux"),("36 rue Gabriel Péri","92120","Montrouge"),("12 rue de Paris","94300","Vincennes"),("5 avenue Foch","94100","Saint-Maur-des-Fossés"),("27 rue du Général Leclerc","92100","Boulogne-Billancourt"),("54 avenue de la République","92120","Montrouge"),("3 rue Victor Hugo","93400","Saint-Ouen-sur-Seine"),("18 rue de la Paix","78000","Versailles"),("41 boulevard de la Liberté","92320","Châtillon"),("10 rue Carnot","94270","Le Kremlin-Bicêtre"),("22 avenue du Président Wilson","93200","Saint-Denis"),("6 rue Thiers","92100","Boulogne-Billancourt"),("71 rue d'Alésia","75014","Paris"),("2 rue des Rosiers","75004","Paris"),("45 rue de Vaugirard","75006","Paris"),("13 avenue Daumesnil","75012","Paris")]
noms=[("Lefèvre","Claire"),("Moreau","Julien"),("Garnier","Sophie"),("Rousseau","Nicolas"),("Fontaine","Amélie"),("Chevalier","Antoine"),("Blanc","Manon"),("Guérin","Thomas"),("Faure","Chloé"),("Roux","Mathieu"),("Vincent","Pauline"),("Mercier","Adrien"),("Lambert","Inès"),("Bonnet","Lucas"),("François","Émilie"),("Legrand","Maxime"),("Gauthier","Sarah"),("Perrin","Benoît"),("Morel","Laura"),("Girard","Romain"),("André","Céline"),("Mathieu","Hélène"),("Clément","Victor"),("Henry","Margaux"),("Robin","Paul")]
rdf=[("Dégât des eaux","Fuite","Salle de bain","Mur|Sol","Carrelage","","Plomberie","Auréole au plafond du voisin du dessous","Fuite probable sur l'évacuation de la baignoire"),
 ("Dégât des eaux","Infiltration","Chambre","Plafond","","","Toiture","Gouttes au plafond par temps de pluie","Infiltration en provenance de la toiture terrasse"),
 ("Dégât des eaux","Fuite","Cuisine","Sol","Parquet","Lave-vaisselle","Plomberie","Parquet gondolé devant l'évier","Fuite sous l'évier ou sur l'alimentation du lave-vaisselle"),
 ("Dégât des eaux","Infiltration","Salon","Mur|Facade","","","Facade","Tache d'humidité sur le mur extérieur","Infiltration par la façade ou une menuiserie"),
 ("Dégât des eaux","Fuite","Salle de bain","Mur","Carrelage","","Plomberie","Joints noircis et odeur d'humidité","Défaut d'étanchéité du receveur de douche"),
 ("Dégât des eaux","Fuite","Buanderie","Sol","Carrelage","Lave-linge","Plomberie","Eau au pied du lave-linge","Fuite sur l'alimentation ou l'évacuation du lave-linge"),
 ("Dégât des eaux","Humidite","Cave","Mur|Sol","Béton","","Plomberie","Flaque récurrente au sol","Remontée ou fuite sur canalisation enterrée")]
rdfs=[("Dégât des eaux","Fuite","Salle de bain","Mur|Sol","Carrelage","","Plomberie","Auréole persistante après une première recherche","RDF sans origine trouvée : ouverture du tablier de baignoire et du doublage"),
 ("Dégât des eaux","Fuite","Cuisine","Cloison","Carrelage","Lave-vaisselle","Plomberie","Humidité persistante derrière les meubles","RDF non concluant : dépose de la crédence et sondage de la cloison")]
visio=[("Dégât des eaux","Fuite","Salle de bain","Sol","Carrelage","Chauffe-eau","Plomberie","Petite fuite visible sous le chauffe-eau","Constat à distance avec l'assuré"),
 ("Dégât des eaux","Infiltration","Chambre","Plafond","","","Toiture","Tache sèche au plafond","Qualification à distance avant éventuel déplacement")]
ai=0; ni=0
def jours():
    d=datetime.date(2026,12,2); out=[]
    while len(out)<20:
        if d.weekday()<5: out.append(d)
        d+=datetime.timedelta(1)
    return out
J=jours()
def build(ins,prefix,tag,plan):
    global ai,ni
    rows=[H]
    for k,(typ,prio) in enumerate(plan):
        a=addr[ai%len(addr)]; ai+=1; n=noms[ni%len(noms)]; ni+=1
        s={'RDF':rdf,'RDFS':rdfs,'Visio':visio}[typ]; s=s[k%len(s)]
        d0=J[(ai)%10]; d1=J[(ai)%10+1]; d2=J[(ai)%10+3]
        h=random.choice(["09:00","10:30","14:00","16:00"])
        mob="06"+"".join(random.choice("0123456789") for _ in range(8))
        fixe="01"+"".join(random.choice("0123456789") for _ in range(8)) if k%3==1 else ""
        appt=k%3!=2
        pre="Accord du bénéficiaire pour investigations destructives" if typ=="RDFS" else ""
        r=[f"{prefix}-2026-{random.randint(100000,999999)}",typ,prio,n[0],n[1],mob,fixe,f"cadelisthomas7+{tag}{k+1}@gmail.com",a[0],"",a[1],a[2],"Habitation","Appartement" if appt else "Maison",str(random.randint(1,6)) if appt else "",f"B{random.randint(100,999)}" if appt else "",s[0],s[1],s[2],s[3],s[4],s[5],s[6],s[7],s[8],pre,d0.strftime("%d/%m/%Y"),f"{d0:%d/%m/%Y} {h}",f"{d1:%d/%m/%Y} 10:00",f"{d2:%d/%m/%Y} 15:00","","","","","Oui","Oui",f"Jeu de démonstration {ins}"]
        assert len(r)==37
        rows.append(";".join(r))
    open(f"demo_import_{tag}.csv","w",encoding="utf-8-sig",newline="").write("\r\n".join(rows)+"\r\n")
    print(tag,len(rows)-1)
build("AXA","AXA-SIN","axa",[("RDF","Haute"),("RDF","Moyenne"),("RDF","Basse"),("RDF","Moyenne"),("RDF","Haute"),("RDF","Moyenne"),("RDFS","Moyenne"),("RDFS","Haute"),("Visio","Basse"),("Visio","Moyenne")])
build("MACIF Paris","MACIF-DOS","macif",[("RDF","Moyenne"),("RDF","Haute"),("RDF","Basse"),("RDF","Moyenne"),("RDF","Moyenne"),("RDFS","Haute"),("Visio","Basse"),("Visio","Moyenne")])
build("MMA","MMA-REF","mma",[("RDF","Basse"),("RDF","Moyenne"),("RDF","Haute"),("RDF","Moyenne"),("RDFS","Moyenne"),("Visio","Basse"),("Visio","Moyenne")])
