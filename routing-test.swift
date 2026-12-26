let routingTest=Routing()
let internalTest=Device(id:101,uid:"built",name:"Built",input:false,output:true,external:false)
let usbTest=Device(id:102,uid:"usb",name:"USB",input:false,output:true,external:true)
let btTest=Device(id:103,uid:"bt",name:"BT",input:false,output:true,external:true)
precondition(routingTest.selectOutput([internalTest],system:101)?.uid=="built")
precondition(routingTest.selectOutput([internalTest,usbTest],system:101)?.uid=="usb")
precondition(routingTest.selectOutput([internalTest,usbTest,btTest],system:101)?.uid=="bt")
precondition(routingTest.selectOutput([internalTest,usbTest],system:101)?.uid=="usb")
precondition(routingTest.selectOutput([internalTest],system:101)?.uid=="built")
routingTest.auto=false
routingTest.outputUID="usb"
precondition(routingTest.selectOutput([internalTest,usbTest,btTest],system:101)?.uid=="usb")
precondition(routingTest.selectOutput([internalTest],system:101)?.uid=="built")
