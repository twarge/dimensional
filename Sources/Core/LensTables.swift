// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// The figures of suppliers' stock lenses, written out from their published
// catalogs by a script in December 2026: LensCatalog.swift reads them.
//
// Thorlabs: every single lens of one glass in the Zemax catalog it publishes
// (THORLABS_MAY_2026.ZMF), its shape as traced there. Left out are lenses
// cemented of several, mounted ones, round cylinder lenses, axicons, and
// those of glasses the app has not got. Each lens's focal length, worked out
// from these figures and the app's own glass, is the catalog's to 0.1 %.
// Two are left out in some coatings, LC4796-A, -B and -C and LF5515-E1: the
// catalog gives them another focal length than the same part uncoated.
// 354140 is as wide as its curve, without the flat rim it is molded with.
//
// Edmund Optics: its positive rectangular cylinder lenses of 30 mm focal
// length or less, from the specifications on its product pages. Its
// acylinders and Focuslight's collimators are not here: neither supplier
// publishes the shape of the curve.
//
// A row is the part, its coatings (`-` for uncoated), its glass, its
// diameter or its height by its length, its thickness, and its front and
// back faces: a radius, 0 for flat, and for an asphere its conic constant
// and what h⁴, h⁶ and on are times. All in millimeters. Edmund's coated
// lenses have part numbers of their own, which are given as the coatings.

extension LensCatalog {
    static let thorlabs = """
        LA0209|E1|barium fluoride|25.4|2.235525|342.5237|0
        LA0259|E1|barium fluoride|12.7|3.13916|18.26793|0
        LA0270|E1|barium fluoride|25.4|4.441447|34.25237|0
        LA0309|E1|barium fluoride|12.7|6.280165|6.850473|0
        LA0506|E1|barium fluoride|12.7|4.568387|9.133964|0
        LA0583|E1|barium fluoride|25.4|10.56033|13.70095|0
        LA0606|E1|barium fluoride|25.4|2.887222|91.33964|0
        LA0618|E1|barium fluoride|25.4|3.187511|68.50473|0
        LA0737|E1|barium fluoride|25.4|3.801352|45.66982|0
        LA0820|E1|barium fluoride|25.4|2.176617|456.6982|0
        LA0835|E1|barium fluoride|25.4|5.857473|22.83491|0
        LA0978|E1|barium fluoride|25.4|2.353439|228.3491|0
        LA1002|- A AB B C|glass|75|12.71|77.26|0
        LA1024|- A B C|glass|2|1|2.067|0
        LA1026|- A B C|glass|2|1|3.101|0
        LA1027|- A AB B C|glass|25.4|7.23|18.02|0
        LA1031|- A AB B C|glass|30|4.73|51.51|0
        LA1036|- A B C|glass|3|1.5|3.101|0
        LA1039|- A B C|glass|3|1.5|4.651|0
        LA1050|- A AB B C|glass|50.8|9.69|51.51|0
        LA1074|- 633 780 A AB B C D YAG|glass|12.7|3.98|10.3|0
        LA1085|- A AB B C|glass|18|4.69|15.45|0
        LA1102|- A AB B C|glass|30|7.31|25.75|0
        LA1116|- A AB B C|glass|6|2.46|5.15|0
        LA1119|- A AB B C|glass|18|3.42|25.75|0
        LA1131|- 633 780 A AB B C D YAG|glass|25.4|5.34|25.75|0
        LA1134|- A AB B C|glass|25.4|4.73|30.9|0
        LA1145|- A AB B C|glass|50.8|12.52|38.63|0
        LA1172|- A AB B C|glass|25.4|2.39|206.03|0
        LA1207|- A AB B C|glass|12.7|2.19|51.51|0
        LA1213|- A AB B C|glass|12.7|2.59|25.75|0
        LA1222|- A AB B C|glass|6|2.1|7.72|0
        LA1229|- A AB B C|glass|25.4|2.89|90.13|0
        LA1237|- A AB B C|glass|30|2.31|257.54|0
        LA1238|- A AB B C|glass|75|19.19|51.51|0
        LA1251|- A AB B C|glass|25|3.6|51.51|0
        LA1252|- A AB B C|glass|25|11.7|13.1|0
        LA1253|- A AB B C|glass|25|2.8|103|0
        LA1254|- A AB B C|glass|25.4|2.1|775.2|0
        LA1255|- A B C|glass|25|5.3|25.76|0
        LA1255|AB|glass|25|5.3|25.8|0
        LA1256|- A AB B C|glass|50.8|5.1|154.52|0
        LA1257|- A AB B C|glass|25|4.1|38.63|0
        LA1258|- A AB B C|glass|25.4|2.1|1033.6|0
        LA1259|- A AB B C|glass|25.4|2.1|1292|0
        LA1270|- A AB B C|glass|18|5.46|12.87|0
        LA1274|- A AB B C|glass|30|8.97|20.6|0
        LA1289|- A AB B C|glass|12.7|3.16|15.45|0
        LA1301|- A AB B C|glass|50.8|5.52|128.77|0
        LA1304|- 633 780 A AB B C YAG|glass|12.7|2.8|20.6|0
        LA1353|- A AB B C|glass|75|10.06|103.01|0
        LA1380|- A AB B C|glass|50.8|4.25|257.54|0
        LA1384|- A AB B C|glass|50.8|8.22|64.38|0
        LA1385|- A AB B C|glass|38.1|10.88|25.84|0
        LA1386|- A AB B C|glass|38.1|7.5|38.76|0
        LA1387|- A AB B C|glass|38.1|6.14|51.68|0
        LA1388|- A AB B C|glass|38.1|4.88|77.52|0
        LA1389|- A AB B C|glass|38.1|4.27|103.36|0
        LA1399|- A AB B C|glass|50.8|6.65|90.13|0
        LA1401|- A AB B C|glass|50.8|16.29|30.9|0
        LA1417|- A AB B C|glass|50.8|7.29|77.26|0
        LA1419|- A AB B C|glass|30|2.52|154.52|0
        LA1422|- A AB B C|glass|25.4|6.37|20.6|0
        LA1433|- 633 780 A AB B C D YAG|glass|25.4|3.05|77.26|0
        LA1461|- A AB B C|glass|25.4|2.62|128.77|0
        LA1464|- 633 780 A AB B C YAG|glass|25.4|2.15|515.08|0
        LA1470|- A AB B C|glass|6|2.27|6.18|0
        LA1472|- A AB B C|glass|9|2.53|10.3|0
        LA1484|- A AB B C|glass|25.4|2.52|154.52|0
        LA1509|- 633 780 A AB B C D YAG|glass|25.4|3.59|51.51|0
        LA1540|- 633 780 A AB B C D YAG|glass|12.7|5.12|7.72|0
        LA1541|- A AB B C|glass|30|2.78|103.01|0
        LA1560|- A AB B C D|glass|12.7|3.47|12.87|0
        LA1576|- A AB B C|glass|9|3.44|6.18|0
        LA1608|- 633 780 A AB B C D YAG|glass|25.4|4.14|38.63|0
        LA1610|- A AB B C|glass|12.7|3|18.08795|0
        LA1611|- A AB B C|glass|12.7|3|31.00791|0
        LA1612|- A AB B C|glass|12.7|2.5|38.75988|0
        LA1613|- A AB B C|glass|12.7|2.2|64.5998|0
        LA1614|- A AB B C|glass|12.7|2.2|77.51977|0
        LA1615|- A AB B C|glass|12.7|2.2|90.43973|0
        LA1616|- A AB B C|glass|12.7|2.2|103.3597|0
        LA1617|- A AB B C|glass|12.7|2.2|129.1996|0
        LA1618|- A AB B C|glass|12.7|2.2|155.0395|0
        LA1619|- A AB B C|glass|12.7|2.2|180.8795|0
        LA1620|- A AB B C|glass|12.7|2.2|206.7194|0
        LA1621|- A AB B C|glass|12.7|2.2|232.5593|0
        LA1622|- A AB B C|glass|12.7|2.2|258.3992|0
        LA1623|- A AB B C|glass|12.7|2|310.0791|0
        LA1624|- A AB B C|glass|12.7|2|387.5988|0
        LA1625|- A AB B C|glass|12.7|2|439.2787|0
        LA1626|- A AB B C|glass|12.7|2|516.7984|0
        LA1627|- A AB B C|glass|12.7|2|775.1977|0
        LA1628|- A AB B C|glass|12.7|2|1033.597|0
        LA1629|- A AB B C|glass|12.7|2|1291.996|0
        LA1630|- A AB B C|glass|25.4|2.5|180.8795|0
        LA1631|- A AB B C|glass|25.4|2.4|232.5593|0
        LA1632|- A AB B C|glass|25.4|2.2|310.0791|0
        LA1633|- A AB B C|glass|25.4|2.2|439.2787|0
        LA1634|- A AB B C|glass|50.8|4.8|180.8795|0
        LA1635|- A AB B C|glass|50.8|4.5|232.5593|0
        LA1636|- A AB B C|glass|50.8|4|310.0791|0
        LA1637|- A AB B C|glass|50.8|3.8|439.2787|0
        LA1700|- A AB B C|glass|6|1.79|15.45|0
        LA1708|- 633 780 A AB B C YAG|glass|25.4|2.78|103.01|0
        LA1725|- A AB B C|glass|50.8|4.57|206.03|0
        LA1727|- A AB B C|glass|50.8|3.83|386.31|0
        LA1740|- A AB B C|glass|75|24.18|43.78|0
        LA1765|- A AB B C|glass|30|5.53|38.63|0
        LA1779|- A AB B C|glass|50.8|3.62|515.08|0
        LA1805|- 633 780 A AB B C YAG|glass|25.4|8.64|15.45|0
        LA1832|- A AB B C|glass|30|2.62|128.77|0
        LA1859|- A AB B C|glass|18|7.08|10.3|0
        LA1907|- A AB B C|glass|30|3.05|77.26|0
        LA1908|- 633 780 A AB B C YAG|glass|25.4|2.31|257.54|0
        LA1951|- A AB B C D|glass|25.4|11.74|13.08|0
        LA1978|- 633 780 A AB B C YAG|glass|25.4|2.2|386.31|0
        LA1979|- A AB B C|glass|50.8|6.18|103.01|0
        LA1986|- A AB B C|glass|25.4|3.26|64.38|0
        LA2024|- A B C|N-SF11|2|1|3.139|0
        LA2026|- A B C|N-SF11|2|1|4.708|0
        LA2036|- A B C|N-SF11|3|1.5|4.708|0
        LA2039|- A B C|N-SF11|3|1.5|7.062|0
        LA4001|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|6.03|6.883853|0
        LA4002|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|3.72|11.46225|0
        LA4003|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|3.11|16.04618|0
        LA4004|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|2.09|68.7443|0
        LA4005|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|2.05|80.21208|0
        LA4006|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|2.02|91.6778|0
        LA4007|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.98|114.606|0
        LA4008|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.95|137.5319|0
        LA4009|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.93|160.4568|0
        LA4010|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.91|183.381|0
        LA4011|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.9|206.305|0
        LA4012|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.89|229.2287|0
        LA4013|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.874|275.0756|0
        LA4014|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.86|343.8456|0
        LA4015|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.85|389.6921|0
        LA4016|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.84|458.4617|0
        LA4017|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.83|687.6932|0
        LA4018|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.82|916.9245|0
        LA4019|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|1.82|1146.156|0
        LA4021|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|10.47|13.75387|0
        LA4022|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|5.11|27.50841|0
        LA4023|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.5|160.4582|0
        LA4024|- A B C|fused silica|2|1|1.834|0
        LA4025|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.44|183.3793|0
        LA4026|- A B C|fused silica|2|1|2.751|0
        LA4027|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.39|206.2967|0
        LA4028|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.29|275.0609|0
        LA4029|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.21|389.6845|0
        LA4030|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.12|687.6907|0
        LA4031|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.09|916.9231|0
        LA4032|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.07|1146.155|0
        LA4033|- A AB B C UV|fused silica|50.8|8.94|57.30888|0
        LA4034|- A AB B C UV|fused silica|50.8|7.13|80.22141|0
        LA4035|- A AB B C UV|fused silica|50.8|5.02|160.457|0
        LA4036|- A B C|fused silica|3|1.5|2.751|0
        LA4037|- A AB B C UV|fused silica|50.8|4.77|183.3751|0
        LA4038|- A AB B C UV|fused silica|50.8|4.57|206.3|0
        LA4039|- A B C|fused silica|3|1.5|4.126|0
        LA4040|- A AB B C UV|fused silica|50.8|4.18|275.0708|0
        LA4041|- A AB B C UV|fused silica|50.8|3.83|389.693|0
        LA4042|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|2.54|27.49828|0
        LA4043|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|2.15|57.31|0
        LA4052|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|25.4|8.2|16.1|0
        LA4078|A B C|fused silica|50.8|14.15|34.51|0
        LA4078|- AB UV|fused silica|50.8|14.14|34.5|0
        LA4102|- 1064 1550 532 633 A AB B C UV YAG|fused silica|25.4|2.88|92.02|0
        LA4102|405|fused silica|25.4|8.2|16.1|0
        LA4130|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|12.7|2.93|18.4|0
        LA4148|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|25.4|5.82|23|0
        LA4158|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|25.4|2.7|115.02|0
        LA4184|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|25.4|2.35|230.04|0
        LA4194|- A AB B C UV|fused silica|6|2|9.2|0
        LA4236|- 1064 1550 405 532 633 AB UV YAG|fused silica|25.4|3.41|57.51|0
        LA4236|A B C|fused silica|25.4|3.42|57.51|0
        LA4246|A B C|fused silica|75|6.08|230.04|0
        LA4246|- AB UV|fused silica|75|6.07|230.04|0
        LA4249|A B C|fused silica|5|2.24|4.6|0
        LA4249|- AB UV|fused silica|5|2.23|4.6|0
        LA4280|- A AB B C UV|fused silica|6|2.61|4.6|0
        LA4306|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|25.4|7.08|18.4|0
        LA4327|- 1064 1550 405 532 633 AB UV YAG|fused silica|12.7|2.38|34.51|0
        LA4327|A B C|fused silica|12.7|2.39|34.51|0
        LA4337|- A AB B C UV|fused silica|50.8|3.7|460.08|0
        LA4372|A B C|fused silica|75|14.04|69.01|0
        LA4372|- AB UV|fused silica|75|14.07|69.01|0
        LA4380|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|25.4|3.78|46.01|0
        LA4384|A B C|fused silica|75|26.85|41.41|0
        LA4384|- AB UV|fused silica|75|26.84|41.4|0
        LA4464|- A AB B C UV|fused silica|50.8|19.79|27.6|0
        LA4538|A B C|fused silica|50.8|5.84|115.02|0
        LA4538|- AB UV|fused silica|50.8|5.83|115.02|0
        LA4545|- A AB B C UV|fused silica|50.8|10.64|46|0
        LA4579|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|25.4|2.58|138.02|0
        LA4600|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|12.7|2.24|46.01|0
        LA4647|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|12.7|4.34|9.2|0
        LA4663|- 1064 1550 405 532 633 AB UV YAG|fused silica|25.4|2.17|460.08|0
        LA4663|A B C|fused silica|25.4|2.18|460.08|0
        LA4716|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|25.4|2.23|345.06|0
        LA4725|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|25.4|4.42|34.51|0
        LA4745|A B C|fused silica|50.8|3.94|345.06|0
        LA4745|- AB UV|fused silica|50.8|3.93|345.06|0
        LA4765|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|12.7|2.69|23|0
        LA4782|A B C|fused silica|50.8|4.41|230.04|0
        LA4782|- AB UV|fused silica|50.8|4.4|230.04|0
        LA4795|A B C|fused silica|75|10.99|92.02|0
        LA4795|- AB UV|fused silica|75|10.98|92.01|0
        LA4855|A B C|fused silica|50.8|5.36|138.02|0
        LA4855|- AB UV|fused silica|50.8|5.35|138.02|0
        LA4874|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|25.4|3.17|69.01|0
        LA4904|- A AB B C UV|fused silica|50.8|7.84|69.01|0
        LA4917|A B C|fused silica|6|2.19|6.9|0
        LA4917|- AB UV|fused silica|6|2.18|6.9|0
        LA4924|- 1064 1550 405 532 633 A AB B C UV YAG|fused silica|25.4|3|80.51|0
        LA4936|- 1064 1550 405 532 633 AB UV YAG|fused silica|12.7|3.34|13.8|0
        LA4936|A B C|fused silica|12.7|3.35|13.8|0
        LA4966|A B C|fused silica|6|1.83|13.8|0
        LA4966|- AB UV|fused silica|6|1.82|13.8|0
        LA4984|A B C|fused silica|50.8|6.58|92.02|0
        LA4984|- AB UV|fused silica|50.8|6.57|92.01|0
        LA5010|-|calcium fluoride|12.7|2.47|43.38|0
        LA5012|- D E1|calcium fluoride|25.4|3.25|65.08|0
        LA5025|-|calcium fluoride|12.7|4.05|10.85|0
        LA5030|-|calcium fluoride|12.7|3.65|13.02|0
        LA5040|-|calcium fluoride|12.7|3.2|17.35|0
        LA5042|- D E1|calcium fluoride|25.4|4.58|32.54|0
        LA5183|- D E1|calcium fluoride|12.7|2.45|21.69|0
        LA5200|-|calcium fluoride|50.8|3.744|433.88|0
        LA5210|-|calcium fluoride|50.8|11.21|43.384|0
        LA5215|-|calcium fluoride|50.8|8.161|65.08|0
        LA5220|-|calcium fluoride|50.8|6.8|86.77|0
        LA5230|-|calcium fluoride|50.8|5.5|130.15|0
        LA5250|-|calcium fluoride|50.8|4.49|216.94|0
        LA5255|- D E1|calcium fluoride|25.4|2.74|108.47|0
        LA5315|- D E1|calcium fluoride|12.7|4.26|8.67|0
        LA5370|- D E1|calcium fluoride|25.4|7.52|17.35|0
        LA5458|- D E1|calcium fluoride|12.7|2.08|34.71|0
        LA5464|- D E1|calcium fluoride|25.4|2.37|216.94|0
        LA5714|- D E1|calcium fluoride|25.4|2.93|86.77|0
        LA5763|- D E1|calcium fluoride|25.4|6.1|21.69|0
        LA5817|- D E1|calcium fluoride|25.4|3.9|43.38|0
        LA5835|- D E1|calcium fluoride|25.4|2.18|433.88|0
        LA5956|- D E1|calcium fluoride|25.4|2.24|325.41|0
        LA6002|-|magnesium fluoride|25.4|6.9|18.85|0
        LA6004|-|magnesium fluoride|25.4|5|28.27|0
        LA6005|-|magnesium fluoride|25.4|4.3|37.77|0
        LA6006|-|magnesium fluoride|25.4|3.2|56.55|0
        LA6007|-|magnesium fluoride|25.4|3.2|75.4|0
        LA6008|-|magnesium fluoride|25.4|2.8|94.25|0
        LA6009|-|magnesium fluoride|25.4|2.6|188.5|0
        LA6010|-|magnesium fluoride|25.4|2.4|377|0
        LA7028|E2 E3 E4|zinc selenide|25.4|4|209|0
        LA7228|E2 E3 E4|zinc selenide|25.4|4|280.5|0
        LA7234|E2 E3 E4|zinc selenide|25.4|2.076662|1051.996|0
        LA7261|E2 E3 E4|zinc selenide|25.4|4|140.5|0
        LA7270|E2 E3 E4|zinc selenide|25.4|2.114998|701.3308|0
        LA7477|E2 E3 E4|zinc selenide|12.7|2.981113|21.03992|0
        LA7542|E2 E3 E4|zinc selenide|25.4|4.340427|35.6276|0
        LA7656|E2 E3 E4|zinc selenide|25.4|4|70.2|0
        LA7660|E2 E3 E4|zinc selenide|25.4|4|105.2|0
        LA7673|E2 E3 E4|zinc selenide|12.7|2.360497|56.10646|0
        LA7733|E2 E3 E4|zinc selenide|12.7|2.728128|28.05323|0
        LA7753|E2 E3 E4|zinc selenide|25.4|2.057495|1402.662|0
        LA8019|E|silicon|25.4|4|485.06|0
        LA8020|E|silicon|25.4|4|242.53|0
        LA8023|E|silicon|25.4|2.066505|1212.65|0
        LA8126|E|silicon|12.7|2.417441|48.50601|0
        LA8281|E|silicon|25.4|3.32333|61.60263|0
        LA8308|E|silicon|12.7|2.558479|36.37951|0
        LA8336|E|silicon|25.4|4|363.8|0
        LA8599|E|silicon|25.4|2.044336|1818.975|0
        LA8810|E|silicon|25.4|2.033252|2425.3|0
        LA8862|E|silicon|25.4|4|121.28|0
        LA8943|E|silicon|12.7|2.208045|97.01202|0
        LA8949|E|silicon|25.4|4|181.9|0
        LA9015|E3|germanium|12.7|2.33653|60.07756|0
        LA9280|E3|germanium|12.7|2.167911|120.1551|0
        LA9410|E3|germanium|12.7|2.449693|45.05817|0
        LA9509|E3|germanium|25.4|3.064391|76.29851|0
        LA9659|E3|germanium|25.4|4|150.34|0
        LA9701|E3|germanium|25.4|4|451.01|0
        LA9702|E3|germanium|25.4|2.035796|2252.909|0
        LA9792|E3|germanium|25.4|4|601.35|0
        LA9928|E3|germanium|25.4|1.8|300.67|0
        LA9942|E3|germanium|25.4|2.026847|3003.878|0
        LA9953|E3|germanium|25.4|2.053695|1501.939|0
        LA9977|E3|germanium|25.4|4|225.51|0
        LB1014|- A AB B C|glass|12.7|3.43|25.15|-25.15
        LB1027|- A AB B C|glass|25.4|6.12|40.13|-40.13
        LB1056|- A AB B C|glass|25.4|2.63|257.09|-257.09
        LB1092|- A AB B C|glass|12.7|4.7|14.61|-14.61
        LB1106|- A AB B C|glass|50.8|8.12|127.37|-127.37
        LB1157|- A AB B C|glass|6|2.43|9.87|-9.87
        LB1187|- A AB B C|glass|12.7|2.19|102.64|-102.64
        LB1199|- A AB B C|glass|50.8|6.16|204.98|-204.98
        LB1212|- A AB B C|glass|9|2.82|20.11|-20.11
        LB1247|- A AB B C|glass|50.8|3.84|771.96|-771.96
        LB1258|- A AB B C|glass|12.7|3.14|30.36|-30.36
        LB1294|- A AB B C|glass|25.4|2.9|179.78|-179.78
        LB1309|- A AB B C|glass|50.8|11.84|75.19|-75.19
        LB1374|- A AB B C|glass|50.8|7.24|153.28|-153.28
        LB1378|- A AB B C|glass|12.7|2.8|40.72|-40.72
        LB1391|- A AB B C|glass|25.4|2.39|411.65|-411.65
        LB1406|- A AB B C|glass|6|2.26|11.96|-11.96
        LB1409|- A AB B C|glass|25.4|2.16|1029.79|-1029.79
        LB1437|- A AB B C|glass|25.4|3.05|154|-154
        LB1450|- A AB B C|glass|12.7|3.88|19.92|-19.92
        LB1471|- A AB B C|glass|25.4|5.24|50.6|-50.6
        LB1475|- A AB B C|glass|25.4|2.21|772.24|-772.24
        LB1494|- A AB B C|glass|9|3.6|11.71|-11.71
        LB1596|- A AB B C|glass|25.4|4.67|61.01|-61.01
        LB1607|- A AB B C|glass|50.8|6.62|179.14|-179.14
        LB1630|- A AB B C|glass|50.8|9.47|101.38|-101.38
        LB1676|- A AB B C|glass|25.4|3.58|102.4|-102.4
        LB1723|- A AB B C|glass|50.8|14.44|59.24|-59.24
        LB1757|- A AB B C|glass|25.4|7.74|29.52|-29.52
        LB1761|- A AB B C|glass|25.4|8.98|24.53|-24.53
        LB1779|- A AB B C|glass|25.4|2.52|308.62|-308.62
        LB1811|- A AB B C|glass|25.4|6.79|34.86|-34.86
        LB1844|- A AB B C|glass|12.7|2.59|51.06|-51.06
        LB1859|- A AB B C|glass|50.8|3.63|1029.54|-1029.54
        LB1862|- A AB B C|glass|50.8|4.57|411.28|-411.28
        LB1869|- A AB B C|glass|25.4|2.31|514.68|-514.68
        LB1889|- A AB B C|glass|50.8|5.52|256.59|-256.59
        LB1901|- A AB B C|glass|25.4|4.12|76.55|-76.55
        LB1904|- A AB B C|glass|25.4|3.26|128.21|-128.21
        LB1909|- A AB B C|glass|50.8|4.26|514.35|-514.35
        LB1917|- A AB B C|glass|50.8|5.1|308.17|-308.17
        LB1945|- A AB B C|glass|25.4|2.79|205.55|-205.55
        LB4003|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|3.31|27.07|-27.07
        LB4030|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|6.67|35.72|-35.72
        LB4096|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|5.65|45.09|-45.09
        LB4140|- 1064 1550 532 A AB B C UV YAG|fused silica|50.8|7.76|136.79|-136.79
        LB4223|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.23|689.76|-689.76
        LB4265|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|3.18|137.52|-137.52
        LB4280|- 1064 1550 532 A AB B C UV YAG|fused silica|6|2.56|8.77|-8.77
        LB4282|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.88|183.57|-183.57
        LB4293|- 1064 1550 532 A AB B C UV YAG|fused silica|50.8|3.7|919.57|-919.57
        LB4330|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|4.38|68.31|-68.31
        LB4374|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.18|919.81|-919.81
        LB4453|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.35|459.7|-459.7
        LB4537|- 1064 1550 532 A AB B C UV YAG|fused silica|6|2.18|13.44|-13.44
        LB4545|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.59|275.63|-275.63
        LB4553|- 1064 1550 532 A AB B C UV YAG|fused silica|50.8|12.51|66.98|-66.98
        LB4592|- 1064 1550 532 A AB B C UV YAG|fused silica|50.8|15.57|52.63|-52.63
        LB4700|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|2.92|36.34|-36.34
        LB4710|- 1064 1550 532 A AB B C UV YAG|fused silica|50.8|5.35|275.2|-275.2
        LB4738|- 1064 1550 532 A AB B C UV YAG|fused silica|6|2|18.08|-18.08
        LB4743|- 1064 1550 532 A AB B C UV YAG|fused silica|5|2.22|8.83|-8.83
        LB4821|- 1064 1550 532 A AB B C UV YAG|fused silica|50.8|10.29|90.36|-90.36
        LB4837|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|2.7|229.61|-229.61
        LB4842|- 1064 1550 532 A AB B C UV YAG|fused silica|50.8|6.54|182.99|-182.99
        LB4854|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|4.15|17.72|-17.72
        LB4879|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|7.44|30.98|-30.98
        LB4910|- 1064 1550 532 A AB B C UV YAG|fused silica|50.8|4.41|459.38|-459.38
        LB4913|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|3.41|114.48|-114.48
        LB4915|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|2.69|45.58|-45.58
        LB4941|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|3.77|91.41|-91.41
        LB4972|- 1064 1550 532 A AB B C UV YAG|fused silica|50.8|5.82|229.11|-229.11
        LB5247|- E|calcium fluoride|25.4|4.53|64.385|-64.385
        LB5284|- E|calcium fluoride|25.4|5.886|42.475|-42.475
        LB5454|- E|calcium fluoride|25.4|2.933|173.094|-173.094
        LB5552|- E|calcium fluoride|25.4|3.882|86.178|-86.178
        LB5766|- E|calcium fluoride|12.7|5.599|12.105|-12.105
        LB5774|- E|calcium fluoride|25.4|10.965|20.23|-20.232
        LB5864|- E|calcium fluoride|12.7|3.189|34.219|-34.219
        LB5922|- E|calcium fluoride|12.7|4.518|16.641|-16.641
        LB7002|E3|zinc selenide|12.7|2.36|111.52|-111.52
        LB7436|E3|zinc selenide|12.7|2.98|41.19|-41.19
        LB7638|E3|zinc selenide|25.4|2.58|279.78|-279.78
        LB7639|E3|zinc selenide|12.7|2.73|55.3|-55.3
        LB7834|E3|zinc selenide|25.4|2.77|209.59|-209.59
        LB7887|E3|zinc selenide|25.4|2.29|560.4|-560.4
        LB7896|E3|zinc selenide|25.4|3.16|139.34|-139.34
        LB7936|E3|zinc selenide|25.4|4.32|69.97|-69.97
        LBF254-040|- A B C|glass|25.4|6.5|24.02|-134.6
        LBF254-050|- A B C|glass|25.4|6.5|30.06|-172
        LBF254-075|- A B C|glass|25.4|5|44.5|-289
        LBF254-100|- A B C|glass|25.4|4|60.02|-353.3
        LBF254-150|- A B C|glass|25.4|4|89.35|-570.49
        LBF254-200|- A B C|glass|25.4|4|121.5|-684.5
        LBF41040|- A AB B C UV|fused silica|25.4|7|22.594|-87.912
        LBF41050|- A AB B C UV|fused silica|25.4|7|28.145|-113.909
        LBF41075|- A AB B C UV|fused silica|25.4|5|41.918|-184.177
        LBF41100|- A AB B C UV|fused silica|25.4|4|55.752|-252.335
        LBF41150|- A AB B C UV|fused silica|25.4|4|83.516|-383.695
        LBF41200|- A AB B C UV|fused silica|25.4|4|111.254|-515.724
        LE1015|- A B C|glass|50.8|6.18|65.16|171.6
        LE1076|- A B C|glass|50.8|9.7|30.34|65.8
        LE1104|- A B C|glass|25.4|3.05|49.06|131.56
        LE1156|- A B C|glass|25.4|3.26|40.6|106.9
        LE1202|- A B C|glass|25.4|2.79|66.15|182.19
        LE1234|- A B C|glass|25.4|3.59|32.14|82.23
        LE1418|- A B C|glass|50.8|7.29|47.87|119.32
        LE1613|- A B C|glass|50.8|5.53|82.54|224.67
        LE1929|- A B C|glass|25.4|2.52|100.89|288.2
        LE1985|- A B C|glass|50.8|5.1|100.08|279.12
        LE4125|- UV|fused silica|50.8|7.84|46.53|135.25
        LE4150|- UV|fused silica|50.8|5|165.37|582.75
        LE4173|- UV|fused silica|25.4|4|31|91.17
        LE4197|- UV|fused silica|25.4|3.18|47.64|149.76
        LE4329|- UV|fused silica|25.4|2.59|97.61|330.58
        LE4412|- UV|fused silica|50.8|10.65|30.55|80.94
        LE4467|- UV|fused silica|25.4|2.88|64.24|209.81
        LE4484|- UV|fused silica|25.4|2.35|166.75|603.39
        LE4560|- UV|fused silica|50.8|6.58|63.02|193.41
        LE4822|- UV|fused silica|50.8|5|356.69|1580.24
        LE4950|- UV|fused silica|25.4|2.18|348|1425.69
        LE4984|- UV|fused silica|50.8|5.36|97.61|327.59
        LE5183|- E|calcium fluoride|25.4|8.9|15|146.95
        LE5183|E1|calcium fluoride|25.4|8.85683|15|146.9481
        LE5234|- E E1|calcium fluoride|12.7|3|20|49.08
        LE5243|- E E1|calcium fluoride|12.7|3|15|52.79
        LE5382|- E E1|calcium fluoride|25.4|4|35|78.62
        LE5414|- E E1|calcium fluoride|25.4|4|40|75.89
        LE5656|- E E1|calcium fluoride|25.4|4|150|290.83
        LE5714|- E E1|calcium fluoride|25.4|4|250|638.52
        LE5801|- E|calcium fluoride|25.4|7.13|15.5|55.2
        LE5801|E1|calcium fluoride|25.4|7.133273|15.5|55.20143
        LE5802|- E E1|calcium fluoride|25.4|5.57|15.5|28.02
        LE5803|- E E1|calcium fluoride|25.4|4|20|36.81
        LE5838|- E E1|calcium fluoride|12.7|4.73|7.5|72.44
        LE5990|- E E1|calcium fluoride|25.4|4|125|317.77
        LE7031|E3|zinc selenide|25.4|4|28.36071|32.6213
        LE7117|E3|zinc selenide|25.4|4|219.5739|274.5413
        LE7185|E3|zinc selenide|25.4|4.703196|15.5|22.57621
        LE7199|E3|zinc selenide|25.4|4|293.0482|367.4901
        LE7246|E3|zinc selenide|12.7|2.897532|7.5|9.02583
        LE7276|E3|zinc selenide|12.7|3|7.5|7.84632
        LE7495|E3|zinc selenide|25.4|4|146.0973|181.5899
        LE7667|E3|zinc selenide|25.4|4|42.71293|50.66274
        LE7898|E3|zinc selenide|25.4|4|57.69371|69.69105
        LE7963|E3|zinc selenide|12.7|3|10.879|11.32317
        LE7981|E3|zinc selenide|25.4|4|15.5|16.89982
        LE7996|E3|zinc selenide|25.4|4|20.96461|23.26596
        LC1054|- A B C|glass|12.7|3|-12.86|0
        LC1060|- A B C|glass|12.7|3|-15.43|0
        LC1093|- A B C|glass|50.8|4|-51.46|0
        LC1120|- A B C|glass|25.4|4|-51.46|0
        LC1254|- A B C|glass|25|4|-51.51|0
        LC1258|- A B C|glass|25|3.5|-38.63|0
        LC1259|- A B C|glass|25|3.5|-25.75|0
        LC1315|- A B C|glass|50.8|3.5|-38.63|0
        LC1439|- A B C|glass|12.7|3.5|-25.73|0
        LC1582|- A B C|glass|25.4|3.5|-38.63|0
        LC1611|- A B C|glass|50.8|4|-77.19|0
        LC1715|- A B C|glass|25.4|3.5|-25.73|0
        LC1906|- A B C|glass|9|2|-13.89|0
        LC1975|- A B C|glass|6|2|-12.35|0
        LC2067|- A B C|N-SF11|9|2|-7.01|0
        LC2265|- A B C|N-SF11|12.7|3|-11.67|0
        LC2632|- A B C|N-SF11|6|2|-9.34|0
        LC2679|- A B C|N-SF11|25.4|3.5|-23.35|0
        LC2873|- A B C|N-SF11|9|2.5|-14.01|0
        LC2969|- A B C|N-SF11|6|1.5|-4.67|0
        LC4210|- 1064 1550 532 A AB-Z B C UV YAG|fused silica|12.7|3|-11.5|0
        LC4232|- 1064 1550 532 A AB-Z B C UV YAG|fused silica|12.7|3.5|-46|0
        LC4252|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|3|-13.8|0
        LC4291|1064 532 A AB B C YAG|fused silica|8|2|-5.5|0
        LC4291|- 1550 UV|fused silica|8|2|-5.52|0
        LC4357|- 1064 1550 532 AB UV YAG|fused silica|12.7|3.5|-23|0
        LC4357|A B C|fused silica|12.7|3|-13.8|0
        LC4413|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|3.5|-34.5|0
        LC4513|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|3.5|-34.5|0
        LC4573|- 1064 1550 532 A AB B C UV YAG|fused silica|6|2|-4.6|0
        LC4796|- 1064 1550 532 AB UV YAG|fused silica|12.7|3|-13.8|0
        LC4888|- 1064 1550 532 A AB B C UV YAG|fused silica|25.4|3.5|-46|0
        LC4918|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|4|-92|0
        LC4924|- 1064 1550 532 A AB B C UV YAG|fused silica|12.7|2|-9.2|0
        LC5269|- E1|calcium fluoride|25.4|2|-17.35|0
        LC5289|- E1|calcium fluoride|25.4|3|-43.38|0
        LC5401|- E1|calcium fluoride|25.4|2.5|-32.54|0
        LC5749|- E1|calcium fluoride|12.7|2.5|-10.84|0
        LC5893|- E1|calcium fluoride|25.4|4|-216.94|0
        LC5919|- E1|calcium fluoride|12.7|2|-7.81|0
        LC5952|- E1|calcium fluoride|25.4|3.5|-86.77|0
        LC7142|E2 E3 E4|zinc selenide|25.4|2|-280.5323|0
        LC7235|E2 E3 E4|zinc selenide|25.4|2|-70.13308|0
        LC7414|E2 E3 E4|zinc selenide|25.4|2|-140.2662|0
        LC7421|E2 E3 E4|zinc selenide|25.4|2|-105.1996|0
        LC7759|E2 E3 E4|zinc selenide|25.4|2|-35.6276|0
        LD1170|- A B C|glass|25.4|3.5|-77.85|77.85
        LD1357|- A B C|glass|12.7|3.5|-52.09|52.09
        LD1464|- A B C|glass|25.4|3|-52.01|52.01
        LD1613|- A B C|glass|25.4|4|-103.69|103.69
        LD2060|- A B C|N-SF11|12.7|3|-23.99|23.99
        LD2297|- A B C|N-SF11|25.4|3|-39.57|39.57
        LD2568|- A B C|N-SF11|9|2|-14.44|14.43
        LD2746|- A B C|N-SF11|6|1.5|-9.66|9.66
        LD4014|- UV|fused silica|9|3|-17.02|17.02
        LD4103|- UV|fused silica|25.4|3.5|-92.56|92.56
        LD4148|- UV|fused silica|6|3|-11.5|11.49
        LD4269|- UV|fused silica|12.7|3|-28.07|28.06
        LD4271|- UV|fused silica|9|2.5|-8.66|8.65
        LD4293|- UV|fused silica|25.4|3.5|-46.55|46.55
        LD4735|- UV|fused silica|25.4|3.5|-69.56|69.55
        LD4771|- UV|fused silica|12.7|3|-14.26|14.25
        LD4797|- UV|fused silica|6|2.5|-5.89|5.89
        LD4931|- UV|fused silica|25.4|3|-23.47|23.46
        LD5138|- E E1|calcium fluoride|25.4|2.5|-26.41|26.41
        LD5313|- E E1|calcium fluoride|25.4|3|-43.83|43.83
        LD5451|- E E1|calcium fluoride|12.7|2.5|-13.38|13.38
        LD5788|- E E1|calcium fluoride|12.7|3|-22.13|22.13
        LD7071|E3|zinc selenide|25.4|2|-281.1149|281.1149
        LD7503|E3|zinc selenide|25.4|2|-140.8475|140.8475
        LD7671|E3|zinc selenide|25.4|2|-71.83429|71.83429
        LD7877|E3|zinc selenide|25.4|2|-210.9814|210.9814
        LD7902|E3|zinc selenide|25.4|2|-561.6478|561.6478
        LF1015|- A B C|glass|25.4|3|250|95.11
        LF1097|- A B C|glass|25.4|3|100|50.22
        LF1141|- A B C|glass|25.4|3|500|253.2
        LF1544|- A B C|glass|25.4|3|250|112.48
        LF1547|- A B C|glass|25.4|3|100|43.14
        LF1822|- A B C|glass|25.4|3|100|33.65
        LF1988|- A B C|glass|25.4|3|250|126.34
        LF4348|- UV|fused silica|25.4|3.5|150|71.35
        LF4370|- UV|fused silica|25.4|3|150|46.96
        LF4624|- UV|fused silica|25.4|3.5|150|56.61
        LF4706|- UV|fused silica|25.4|3.5|200|106.39
        LF4938|- UV|fused silica|25.4|3|150|34.98
        LF4986|- UV|fused silica|25.4|4|300|180.82
        LF5048|- E E1|calcium fluoride|25.4|4|218.25|105.1
        LF5067|- E E1|calcium fluoride|12.7|2|95.57|7.5
        LF5154|- E E1|calcium fluoride|12.7|3|33.72|16.19
        LF5175|- E E1|calcium fluoride|25.4|4|64.15|30.81
        LF5394|- E E1|calcium fluoride|25.4|4|438.09|211.13
        LF5414|- E E1|calcium fluoride|25.4|4|68.5|15.5
        LF5469|- E E1|calcium fluoride|25.4|4|308.29|15.5
        LF5515|- E|calcium fluoride|25.4|4|41.97|20.16
        LF5807|- E E1|calcium fluoride|25.4|4|328.18|158.12
        LF5847|- E E1|calcium fluoride|12.7|3|20.42|9.79
        LF5895|- E E1|calcium fluoride|25.4|4|30.79|14.8
        LF5961|- E E1|calcium fluoride|25.4|4|86.21|41.44
        LF7053|F|zinc selenide|25.4|4|20.96461|15.53379
        LF7185|F|zinc selenide|12.7|3|10.879|7.645213
        LF7321|F|zinc selenide|25.4|4|57.69371|45.91561
        LF7573|F|zinc selenide|25.4|4|293.0482|240.4727
        LF7589|F|zinc selenide|25.4|4|219.5739|179.7261
        LF7601|F|zinc selenide|25.4|4|23|15.56147
        LF7639|F|zinc selenide|25.4|4|146.0973|118.9774
        AL100100|- A B C|glass|100|36|51.12 -1.023 4.42789265497e-07 2.87150194684e-11 1.92011945598e-15 9.21248030026e-20 -1.60522641215e-24 -5.86383741182e-28 -3.08219143746e-31|0
        AL100200|- A B C|glass|100|19|102.24 -1 4.96460030348e-08 7.40178720783e-13 9.41417027943e-18|0
        AL100200G|- A|glass|100|19|103.8945 -1 4.71615982997e-08 6.96118936585e-13|0
        AL100200H|- B|glass|100|19|102.24 -1 4.96460030348e-08 7.40178720783e-13 9.41417027943e-18|0
        AL108|- A B C|S-LAH64|10|3.7|6.215 -1 0.000200594140561 -1.04984311292e-07 -1.12635556145e-08 -1.02012211407e-10 8.40022622782e-13 4.63623634784e-15 1.20629464535e-16|0
        AL1210|- A B C|S-LAH64|12.5|4.25|7.77 -1 9.84643185238e-05 -6.9905851065e-08 -2.3874993555e-09 -1.13285826046e-11 8.7255437519e-14 2.89673130838e-16 1.76321120227e-18|0
        AL1225|- A B C|glass|12.5|4|12.78 -0.6 1.84298976153e-06 -3.81722515445e-09 -2.43454572628e-11 3.17304955959e-14 -3.70023703087e-15 6.51078206966e-17 -4.96041465981e-19|0
        AL1225G|- A|glass|12.5|3.8|12.98681 -1.00901787 2.50090277128e-05 2.28327111618e-08 1.77427444987e-11|0
        AL1225H|- B|glass|12.5|4|12.78 -0.6 1.84298976153e-06 -3.81722515445e-09 -2.43454572628e-11 3.17304955959e-14 -3.70023703087e-15 6.51078206966e-17 -4.96041465981e-19|0
        AL1225J|- C|glass|12.5|4.2|12.58957 -0.7586606982 1.19468150609e-05 1.66697615758e-08 1.61263781878e-11|0
        AL1512|- A B C|S-LAH64|15|5.28|9.32 -1 5.7598697082e-05 -2.50342201742e-08 -6.75199884842e-10 -2.00184738292e-12 3.86848282005e-15 1.24474770674e-16 -3.65933100739e-19|0
        AL1815|- A B C|S-LAH64|18|6.2|11.65 -1.1 3.69067205091e-05 -1.28546119262e-08 -1.40016765975e-10 -2.51311664812e-13 5.01789877647e-16 5.85587151304e-18 -1.12779440742e-20|0
        AL2018|- A B C|S-LAH64|20|7.1|13.98 -1.4 3.48823757729e-05 -2.32070575136e-08 -1.5360271095e-11 -8.16679982478e-14 1.56699348086e-16 2.26412688281e-19|0
        AL2520|- A B C|S-LAH64|25|7.6|15.54 -1.35 2.36181341859e-05 -1.13030788179e-08 -1.111390565e-11 -2.3981713968e-14 3.03579095134e-17 1.36608146774e-19 -1.88815870252e-22|0
        AL2520G|- A|S-LAH64|25|7.6|15.871 -1.57 2.86468e-05 -2.31409e-08|0
        AL2520H|- B|S-LAH64|25|7.6|15.54 -1.35 2.36181341859e-05 -1.13030788179e-08 -1.111390565e-11 -2.3981713968e-14 3.03579095134e-17 1.36608146774e-19 -1.88815870252e-22|0
        AL2550|- A B C|glass|25|6|25.56 -1.01 3.27039576392e-06 7.72053347503e-10 1.63047273347e-13|0
        AL2550G|- A|glass|25|5.8|25.97363 -1.000983756 3.04078822459e-06 7.20594760626e-10 2.32917540324e-14|0
        AL2550H|- B|glass|25|6|25.56 -1.01 3.27039576392e-06 7.72053347503e-10 1.63047273347e-13|0
        AL2550J|- C|glass|25|6.2|25.17915 -0.7778075408 1.61087420176e-06 5.48105899838e-10 1.29208859965e-13|0
        AL3026|- A B C|S-LAH64|30|9.65|20.2 -1 5.41445415636e-06 -8.04133154443e-10 -2.98711894535e-12 -1.49179271067e-15 1.37773166051e-18 4.42580231929e-21 -3.49276675239e-24|0
        AL4532|- A B C|S-LAH64|45|13.9|24.86 -1 3.02305947687e-06 -1.79878233765e-10 -8.04086380315e-13 1.35145424092e-16 -9.37182284197e-19 1.68493003593e-21 -8.7146448221e-25|0
        AL50100|- A B C|glass|50|10|51.12 -0.575 -4.8366264095e-11 -8.57569151371e-12 -2.01382227248e-15 -4.59779712835e-19|0
        AL50100G|- A|glass|50|9.8|51.94726 -1.323341402 6.66202699255e-07 4.08003998043e-12 2.24938951804e-15 -1.064551465e-19|0
        AL50100H|- B|glass|50|10|51.12 -0.575 -4.8366264095e-11 -8.57569151371e-12 -2.01382227248e-15 -4.59779712835e-19|0
        AL50100J|- C|glass|50|10.2|50.35829 -0.7891187653 2.10405406778e-07 1.76467755846e-11 1.02641014553e-15|0
        AL5040|- A B C|S-LAH64|50|15.5|31.075 -0.744 4.36652213543e-07 -2.27135908783e-10 -1.704217361e-13 -3.68093440488e-17 8.94434591463e-21 1.85011878232e-23 -6.27043331213e-27|0
        AL5040G|- A|S-LAH64|50|15.2|31.74 -0.67 6.62044e-08 -3.25554e-10 -2.03741e-13|0
        AL5040H|- B|S-LAH64|50|15.5|31.075 -0.744 4.36652213543e-07 -2.27135908783e-10 -1.704217361e-13 -3.68093440488e-17 8.94434591463e-21 1.85011878232e-23 -6.27043331213e-27|0
        AL72512|E1|zinc selenide|25.4|7|18.252 -0.9809606 -1.2305775e-05 -9.0757117e-09|0
        AL72512|E3|zinc selenide|25.4|6.16|17.804 -1 -1.4335797e-05|0
        AL72525|E1|zinc selenide|25.4|6|35.83 -1 -2.0494635e-06|0
        AL72525|E3|zinc selenide|25.4|6|35.07 -1 -2.0094416e-06|0
        AL72550|E1|zinc selenide|25.4|5|71.66 -1.07282 -2.5228605e-07|0
        AL72550|E3|zinc selenide|25.4|5|70.133 -1.439601 -1.1330758e-07|0
        AL75150|- A B C|glass|75|15|76.68 -0.675 2.7709219131e-08 6.41818600051e-13 -1.57240143438e-17 -2.77687683723e-21 -2.59016201372e-25|0
        AL75150G|- A|glass|75|15|77.92089 -0.675 2.61953548272e-08 4.58617893091e-13|0
        AL75150H|- B|glass|75|15|76.68 -0.675 2.7709219131e-08 6.41818600051e-13 -1.57240143438e-17 -2.77687683723e-21 -2.59016201372e-25|0
        AL7560|- A B C|glass|75|35.5|30.67 -0.905 1.63659578659e-06 4.12929914721e-10 9.35403746194e-14 2.45306491552e-17 -4.60673775838e-21 5.57723982822e-24 -2.63582113366e-27|0
        ACL108U|- A B|B270|10|5.8|4.185 -0.6027 0.000221|0
        ACL1210U|- A B|B270|12|5.8|5.492 -0.623 8.7e-05|0
        ACL12708U|- A B|B270|12.7|7.5|4.753124 -1.205070934 0.00053324182908 1.11628870058e-05 -3.74556660561e-07 -7.63420166726e-09 1.36022001828e-10|-15.6494
        ACL1512U|- A B|B270|15|8|6.277 -0.6139 6.8e-05|0
        ACL1815U|- A B|B270|18|8.2|7.818 -1.8165 0.0002933|0
        ACL2018U|- A B|B270|20|8|9.4154 -0.63916 1.7e-05|0
        ACL2520U|- A B|B270|25|12|10.462 -0.6265 1.5e-05|0
        ACL25416U|- A B|B270|25.4|14|8.818197 -0.999171523 8.68216737142e-05 6.37601233625e-08 2.40730840081e-09 -1.71890211418e-11|-69.99948
        ACL3026U|- A B|B270|30|11.9|13.551 -0.6301 5.5e-06|0
        ACL4532U|- A B|B270|45|18.5|18.281 -1 2e-06|-130
        ACL5040U|- A B|B270|50|21|20.923 -0.6405 2e-06|0
        ACL50832U|- A B|B270|50.8|25|18.32253 -0.7980727735 3.40362336566e-06 6.83627115163e-09 -1.96560858435e-11|-99.63679
        ACL7560U|- A B|B270|75|30|31.384 -1.911 5e-06|0
        APL0303|- A B|PMMA|3|3|1.4672 -0.5127 0.0008838 0.00012442 -1.496e-05 -1.0446e-05 -3.0094e-06 -6.3135e-07|50
        APL0606|- A B|PMMA|6|4.5|2.8801 -0.5267 0.00013119 4.0187e-06 -1.4129e-07 -2.2005e-08 -1.5555e-09 -8.2393e-11|50
        APL0609|- A B|PMMA|6|4|4.1892 -0.5131 1.2934e-05 -5.9811e-08 -4.2863e-08 -2.6451e-09 -3.394e-11 1.3773e-11|50
        APL0615|- A B|PMMA|6|4|6.6216 -0.4902|50
        APL0618|- A B|PMMA|6|4|7.7461 -0.4812|50
        APL0624|- A B|PMMA|6|4|9.8334 -0.4674|50
        ASL10142|- 1064 532 780 A B C|fused silica|25.4|6|35.82565 -0.6291250563 1.43983730761e-07|0
        354060|AB|D-ZK3|6.325|2.493335|5.609928 -0.5674343108 -2.38792075825e-07 -7.56988640597e-07 -1.69225640588e-08 -2.30594730668e-10|0
        354061|AB|D-ZK3|6.325|2.434332|6.428042 -0.578747328 2.79292431236e-06 -3.95816554719e-07 -1.12425460801e-09 -3.44619613583e-10|0
        354105|AB|D-ZK3|7.2|2.937188|3.214021 -1.455301831 0.00348783005482 -7.54841667932e-06 1.33430965434e-06 -1.82970561411e-08 -6.91293007128e-10|0
        354140|- A AB B C|D-ZK3|1.6|1.019525|0.8406599 -0.9630697972 0.0947656627078 0.0279046075109 0.0054155794638 0.00355365258095 -0.00351892902511|0
        354330|- A B C|D-ZK3|6.325|3.214|2.725382 -0.542123 -2.07771e-05 -0.000137393 2.029328e-05 -2.961194e-06|-2.97904 -12.10285 0.008068905 -0.001725894 0.0001839072 -8.936267e-06
        354330|AB|D-ZK3|5|3.214106|2.725382 -0.5421234096 -2.07771028151e-05 -0.000137392985952 2.0293278729e-05 -2.96119441823e-06|-2.979041 -12.10285288 0.00806890474857 -0.0017258941326 0.000183907199237 -8.93626715806e-06
        354350|- B C|D-ZK3|4.7|3.649|2.591249 -0.902951 0.002903858 0.0001043666 3.714989e-06|0
        354430|- B C|D-ZK3|2|0.991|2.838589 -0.576643|0
        354453|AB|D-ZK3|6|3.134578|2.684149 -0.5176122242 5.98030665102e-05 -1.52761258285e-05 -3.64770760992e-06 1.38127537578e-07 -4.48563757493e-08|0
        354560|- A B C|D-ZK3|6.325|2.773|8.090064 -0.678959 2.394984e-05|0
        354560|AB|D-ZK3|6.33|2.773|8.090064 -0.6789585802 2.39498358731e-05|0
        355390|- A AB B C|D-ZLaF52LA|4.5|1.9|3.879161 -0.431729 -0.008168899 -0.000199569 0.0002200933 -3.982084e-05 2.656612e-06|-3.87916 -0.43173 0.008168899 0.000199569 -0.0002200933 3.982084e-05 -2.656612e-06
        355392|- A AB B C|D-ZLaF52LA|4|2.24|2.175094 -1.276412 0.008869159 -3.082162e-05 -8.56905e-06 -3.809811e-06 1.937629e-07|0
        355397|AB|D-ZLaF52LA|7.2|1.946741|8.789661 -0.9058942165 3.79075829294e-05 -1.56375229936e-07|0
        355660|- A AB B C|D-ZLaF52LA|4|2.5|2.3055 -1.018 0.0049659 5.9166e-05 -2.2739e-06 -2.1289e-06|0
        LJ1014L1|- A B C|glass|18 x 16|4.72|13.12|0
        LJ1054L1|- A B C|glass|25.4 x 28|5.12|39.07|0
        LJ1054L2|- A B C|glass|25.4 x 51|5.12|39.07|0
        LJ1075L1|- A B C|glass|20 x 22|6.74|12.86|0
        LJ1075L2|- A B C|glass|20 x 40|6.74|12.86|0
        LJ1095L1|- A B C|glass|16 x 18|6.13|9.82|0
        LJ1105L1|- A B C|glass|20 x 22|4.22|41.34|0
        LJ1105L2|- A B C|glass|20 x 40|4.22|41.34|0
        LJ1125L1|- A B C|glass|20 x 22|4.57|20.67|0
        LJ1125L2|- A B C|glass|20 x 40|4.57|20.67|0
        LJ1144L1|- A B C|glass|30 x 32|3.43|258.4|0
        LJ1144L2|- A B C|glass|30 x 60|3.43|258.4|0
        LJ1155L1|A B C|glass|16 x 18|5.88|10.18|0
        LJ1212L1|- A B C|glass|20 x 22|5.65|15.5|0
        LJ1212L2|- A B C|glass|20 x 40|5.65|15.5|0
        LJ1227L1|- A B C|glass|6 x 8|3.95|3.28|0
        LJ1227L2|- A B C|glass|6 x 12|3.95|3.28|0
        LJ1258L1|- A B C|glass|50.8 x 53|12.38|39.07|0
        LJ1267L1|- A B C|glass|60 x 62|6.53|129.2|0
        LJ1277L1|- A B C|glass|20 x 22|3.38|129.2|0
        LJ1277L2|- A B C|glass|20 x 40|3.38|129.2|0
        LJ1309L1|- A B C|glass|100 x 90|15.89|103.36|0
        LJ1309L2|- A B C|glass|100 x 145|15.89|103.36|0
        LJ1310L1|- A B C|glass|4 x 6|3.56|2.07|0
        LJ1310L2|- A B C|glass|4 x 8|3.56|2.07|0
        LJ1328L1|- A B C|glass|15 x 17|5.22|10.34|0
        LJ1328L2|- A B C|glass|15 x 30|5.22|10.34|0
        LJ1363L1|- A B C|glass|30 x 32|3.54|206.72|0
        LJ1363L2|- A B C|glass|30 x 60|3.54|206.72|0
        LJ1402L1|- A B C|glass|10 x 12|2.61|20.67|0
        LJ1402L2|- A B C|glass|10 x 20|2.61|20.67|0
        LJ1430L1|- A B C|glass|30 x 32|5.87|31|0
        LJ1477L1|- A B C|glass|30 x 32|5.25|36.17|0
        LJ1516L1|- A B C|glass|30 x 32|3.21|516.8|0
        LJ1516L2|- A B C|glass|30 x 60|3.21|516.8|0
        LJ1558L1|- A B C|glass|30 x 32|3.72|155.1|0
        LJ1558L2|- A B C|glass|30 x 60|3.72|155.1|0
        LJ1567L1|- A B C|glass|30 x 32|5.22|51.68|0
        LJ1567L2|- A B C|glass|30 x 60|5.22|51.68|0
        LJ1598L1|- A B C|glass|4 x 6|3.8|2.02|0
        LJ1598L2|- A B C|glass|4 x 8|3.8|2.02|0
        LJ1622L1|- A B C|glass|25.4 x 28|11.82|13.12|0
        LJ1629L1|- A B C|glass|30 x 32|4.46|77.52|0
        LJ1629L2|- A B C|glass|30 x 60|4.46|77.52|0
        LJ1636L1|- A B C|glass|10 x 12|3.82|7.75|0
        LJ1636L2|- A B C|glass|10 x 20|3.82|7.75|0
        LJ1638L1|- A B C|glass|12.5 x 15|3.85|11.47|0
        LJ1640L1|- A B C|glass|30 x 32|4.69|67.18|0
        LJ1653L1|- A B C|glass|30 x 32|4.09|103.36|0
        LJ1653L2|- A B C|glass|30 x 60|4.09|103.36|0
        LJ1695L1|- A B C|glass|30 x 32|6.8|25.84|0
        LJ1695L2|- A B C|glass|30 x 60|6.8|25.84|0
        LJ1703L1|- A B C|glass|50.8 x 53|11.48|38.76|0
        LJ1728L1|- A B C|glass|50.8 x 53|21.62|26.35|0
        LJ1765L1|- A B C|glass|25.4 x 28|6.64|19.7|0
        LJ1810L1|- A B C|glass|10 x 12|3|12.86|0
        LJ1810L2|- A B C|glass|10 x 20|3|12.86|0
        LJ1821L1|- A B C|glass|20 x 22|4.01|25.84|0
        LJ1821L2|- A B C|glass|20 x 40|4.01|25.84|0
        LJ1822L1|- A B C|glass|10 x 12|6.69|5.01|0
        LJ1836L1|- A B C|glass|30 x 32|3.31|361.76|0
        LJ1874L1|- A B C|glass|7 x 9|4.09|3.98|0
        LJ1874L2|- A B C|glass|7 x 14|4.09|3.98|0
        LJ1878L1|- A B C|glass|10 x 12|5.88|5.17|0
        LJ1878L2|- A B C|glass|10 x 20|5.88|5.17|0
        LJ1895L1|- A B C|glass|100 x 90|21.28|77.52|0
        LJ1909L1|- A B C|glass|13 x 15|6.27|7.08|0
        LJ1918L1|- A B C|glass|4 x 6|2.76|2.99|0
        LJ1918L2|- A B C|glass|4 x 8|2.76|2.99|0
        LJ1934L1|- A B C|glass|20 x 22|3.64|77.52|0
        LJ1942L1|- A B C|glass|10 x 12|4.31|6.56|0
        LJ1942L2|- A B C|glass|10 x 20|4.31|6.56|0
        LJ1960L1|- A B C|glass|10 x 12|3.29|10.34|0
        LJ1960L2|- A B C|glass|10 x 20|3.29|10.34|0
        LJ1996L1|- A B C|glass|60 x 62|5.93|155.1|0
        LJ4107|- A B C|fused silica|23 x 35|11.6|11.68|0
        LJ4147|- A B C|fused silica|30 x 45|3.48|230.04|0
        LJ4305|- A B C|fused silica|20 x 30|6.28|13.8|0
        LJ4359|- A B C|fused silica|7.2 x 11|4.91|3.68|0
        LJ4395|- A B C|fused silica|30 x 45|5.51|46|0
        LJ4426|- A B C|fused silica|20 x 30|7.81|11.5|0
        LJ4748|- A B C|fused silica|10 x 15|4.81|5.84|0
        LJ4794|- A B C|fused silica|10 x 15|3.14|11.5|0
        LJ4862|- A B C|fused silica|15 x 23|4.78|11.5|0
        LJ4878|- A B C|fused silica|20 x 30|3.48|34.5|0
        LJ4918|- A B C|fused silica|9 x 14|5.64|4.6|0
        LK1002L1|- A B C|glass|30 x 32|3|-516.8|0
        LK1006L1|- A B C|glass|12.5 x 15|2|-11.47|0
        LK1030L1|- A B C|glass|30 x 32|3|-129.2|0
        LK1037L1|- A B C|glass|19 x 21|2|-9.82|0
        LK1069L1|- A B C|glass|30 x 32|3|-103.36|0
        LK1085L1|- A B C|glass|15 x 17|2|-10.34|0
        LK1085L2|- A B C|glass|15 x 30|2|-10.34|0
        LK1087L1|- A B C|glass|6 x 8|2|-3.28|0
        LK1087L2|- A B C|glass|6 x 12|2|-3.28|0
        LK1283L1|- A B C|glass|10 x 12|2|-20.67|0
        LK1336L1|- A B C|glass|30 x 32|2|-25.84|0
        LK1363L2|- A B C|glass|7 x 14|2|-3.98|0
        LK1395L1|- A B C|glass|4 x 6|2|-2.02|0
        LK1419L1|- A B C|glass|30 x 32|3|-77.52|0
        LK1426L1|- A B C|glass|10 x 12|2|-12.86|0
        LK1431L1|- A B C|glass|50.8 x 53|2|-38.76|0
        LK1487L1|- A B C|glass|30 x 32|3|-206.72|0
        LK1523L1|- A B C|glass|4 x 6|2|-2.99|0
        LK1526L1|- A B C|glass|20 x 22|3|-41.34|0
        LK1597L2|- A B|glass|4 x 8|2|-2.07|0
        LK1662L1|- A B C|glass|20 x 22|2|-25.84|0
        LK1684L1|- A B C|glass|10 x 12|2|-6.56|0
        LK1743L1|- A B C|glass|30 x 32|3|-51.68|0
        LK1753L1|- A B C|glass|10 x 12|2|-7.75|0
        LK1792L1|- A B C|glass|50.8 x 53|2|-26.35|0
        LK1816L1|- A B C|glass|13 x 15|2|-7.08|0
        LK1836L1|- A B C|glass|10 x 12|2|-5.01|0
        LK1836L2|- A B C|glass|10 x 20|2|-5.01|0
        LK1900L1|- A B C|glass|16 x 18|2|-13.12|0
        LK1913L1|- A B C|glass|30 x 32|2|-36.17|0
        LK1982L1|- A B C|glass|20 x 22|2|-15.5|0
        LK1982L2|- A B C|glass|20 x 40|2|-15.5|0
        LK4155|- A B C UV|fused silica|10 x 15|2|-5.84|0
        LK4166|- A B C UV|fused silica|20 x 30|2|-13.8|0
        LK4245|- A B C UV|fused silica|30 x 45|3|-46|0
        LK4326|- A B C UV|fused silica|15 x 23|2|-11.5|0
        LK4351|- A B C UV|fused silica|7.2 x 11|2|-3.68|0
        LK4372|- A B C UV|fused silica|9 x 14|2|-4.6|0
        LK4385|- A B C UV|fused silica|20 x 30|2|-34.5|0
        LK4498|- A B C UV|fused silica|22 x 33|2|-11.68|0
        LK4767|- A B C UV|fused silica|20 x 30|2|-11.5|0
        LK4836|- A B C UV|fused silica|10 x 15|2|-11.5|0
        LK4989|- A B C UV|fused silica|30 x 45|3|-230.04|0
        AYL108|A B|S-LAH64|10 x 10|3.029|6.215 -1 0.000186802411608 -2.81177042787e-07 -1.14374375213e-08 -6.55312774577e-11 8.22696060758e-13 1.01624731985e-14|0
        AYL1210|A B|S-LAH64|12.5 x 12.5|5|7.769 -1 0.000103142151 -3.1487641e-08 -2.3956768e-09 -1.2553088e-11 2.5966531e-14 9.9276734e-16|0
        AYL1512|A B|S-LAH64|15 x 15|5|9.323 -1 5.67011941772e-05 -2.96952567749e-08 -6.71478171973e-10 -1.9589950963e-12 8.2834399019e-15 6.17935012018e-17|0
        AYL1815|A B|S-LAH64|18 x 18|6|11.653 -0.541 -7.5260568e-06 -7.2065825e-08 -2.7040888e-10 -5.5002321e-13|0
        AYL2018|A B|S-LAH64|20 x 20|6.52|13.984 -1 1.62246862773e-05 -5.28048481142e-09 -3.90735870237e-11 -4.12807402376e-14 1.13336502125e-16 2.55225663641e-19|0
        AYL2520|A B|S-LAH64|25 x 25|7.5|15.538 -1 1.19260745934e-05 -2.93234970898e-09 -1.8718888832e-11 -1.70099612313e-14 3.54815420192e-17 6.52412963346e-20|0
        AYL3026|A B|S-LAH64|30 x 30|8|20.199 -1 5.19100788467e-06 -1.02726265248e-09 -3.16222930429e-12 7.64373372667e-17|0
        AYL4532|A B|S-LAH64|45 x 45|13|24.86 -1 2.97126811957e-06 -2.38531224151e-10 -6.74646102759e-13 -3.7931530748e-16 3.8682267894e-19|0
        AYL5040|A B|S-LAH64|50 x 50|14|31.076 -1 1.46659263495e-06 -1.02956168068e-10 -1.45331618027e-13 -3.07971584359e-17 2.03135481152e-20 5.5700814671e-24|0
        """

    static let edmund = """
        43-856|- 47-763|glass|5 x 10|3|4.13|0
        43-857|- 47-764 69-693 47-958 69-704|glass|5 x 10|1|10.32|0
        25-483|- 25-484 25-485|glass|10 x 10|3|12.92|0
        25-486|- 25-487 25-488|glass|10 x 20|3|12.92|0
        68-029|- 68-043|N-SF11|12.5 x 25|3.8|9.81|0
        68-030|- 68-044|N-SF11|12.5 x 25|3.2|11.77|0
        68-031|- 68-045 69-721 69-773 69-747|glass|12.5 x 25|3.6|10.34|0
        68-032|- 68-046 69-722 69-774 69-748|glass|12.5 x 25|3|12.92|0
        35-020|- 36-208 36-217 36-227|glass|12.7 x 12.7|6.6|6.46|0
        35-021|- 36-209 36-218 36-228|glass|12.7 x 12.7|3|12.92|0
        25-489|- 25-490 25-491|glass|20 x 20|6|12.92|0
        25-492|- 25-493 25-494|glass|20 x 40|6|12.92|0
        46-020|- 48-363|glass|25 x 50|11.03|12.96|0
        34-753|- 34-987 34-999 35-011|glass|25.4 x 25.4|11.55|12.92|0
        13-469|-|fused silica|12.7 x 12.7|3|11.46|0
        13-477|-|fused silica|12.7 x 12.7|3|11.46|0
        """
}
